# Infraestructura como Código (Terraform) + GitOps para Amazon ECS + Multi-Cloud

Esta carpeta reemplaza los scripts imperativos (`aws/deploy_s3.ps1`) por **Infraestructura como Código (IaC)** modular en **Terraform**, automatización **GitOps nativa para Amazon ECS Fargate (sin Kubernetes)** y módulos listos para evolucionar a una arquitectura **Multi-Cloud (AWS + GCP / Azure)**.

---

## 0. Modo Rápido Universal (Windows, Linux y macOS en 1 solo comando)

Si no quieres correr pasos por separado, usa el orquestador universal [`portal_cloud.py`](../portal_cloud.py) (100% Python estándar, funciona igual en Windows y Linux):

```bash
# 1. Despliegue completo (carga credenciales + Terraform + ECR/GitOps + Frontend S3 + túnel Grafana)
python portal_cloud.py up

# 2. Solo subir cambios de código (Backend ECR + GitOps ECS + Frontend S3)
python portal_cloud.py app

# 3. Ver estado de ECS, ALB, RDS y URLs
python portal_cloud.py status

# 4. Reconciliación GitOps manual o modo vigilancia continua
python portal_cloud.py gitops --watch 30

# 5. Abrir túnel seguro SSM hacia Grafana (localhost:3000)
python portal_cloud.py grafana

# 6. Extensión Multi-Cloud (GCP Cloud Run o Azure Container Apps)
python portal_cloud.py multicloud --provider gcp --action plan --var gcp_project_id=MI_PROYECTO

# 7. Destruir todo limpiamente (cierra túneles + terraform destroy)
python portal_cloud.py down
```

---

## 1. Estructura de Archivos

```text
infra/
├── versions.tf                        # Terraform >= 1.5, provider AWS y bloques listos para GCP/Azure
├── providers.tf                       # Configuración del proveedor principal y tags globales
├── variables.tf                       # Variables configurables (AWS Academy LabRole, RDS, ECS, IA, Multi-Cloud)
├── terraform.tfvars.example           # Plantilla de secretos (copiar a terraform.tfvars, ignorado por Git)
├── main.tf                            # Orquestador raíz (invoca modules/aws y extensiones opcionales)
├── outputs.tf                         # Salidas (ALB, S3, ECR, ECS, RDS, túnel SSM y contrato Multi-Cloud)
├── scripts/
│   ├── deploy.ps1                     # Build + Push ECR (tag SHA) + Reconcile ECS + Sync S3 (Windows)
│   └── deploy.sh                      # Equivalente Bash (Git Bash / Linux / macOS)
├── modules/
│   ├── aws/                           # ☁️ Core en AWS (VPC Multi-AZ, S3, RDS, ECR, EC2 Data/Grafana, ALB, ECS Fargate)
│   ├── gcp/                           # ☁️ Módulo Multi-Cloud listo: Google Cloud Run v2 + Artifact Registry
│   └── azure/                         # ☁️ Módulo Multi-Cloud listo: Azure Container Apps + Log Analytics
└── multicloud/
    ├── gcp/                           # Stack independiente GCP conectado automáticamente al ALB de AWS
    └── azure/                         # Stack independiente Azure conectado automáticamente al ALB de AWS

gitops/
├── environments/prod/desired-state.json   # Fuente única de verdad (estado deseado de los 5 servicios ECS)
└── reconcile_ecs.py                       # Agente reconciliador GitOps (Observe -> Diff -> Self-Heal)

.github/workflows/
├── terraform-gitops.yml               # Validación HCL en PR + Plan/Apply en main
├── ci-build-promote.yml               # Pruebas + Build/Push ECR (tag inmutable SHA) + Promoción a GitOps
└── gitops-reconcile-ecs.yml           # Reconciliación CD en commit/revert + detección de deriva cada 30 min
```

---

## 2. Despliegue Paso a Paso con Terraform (AWS Academy o Cuenta Propia)

### Paso 1. Cargar credenciales de AWS
En PowerShell (AWS Academy Learner Lab):
```powershell
. .\aws\credentials.ps1
aws sts get-caller-identity --query Account --output text
```

### Paso 2. Crear `infra/terraform.tfvars` (nunca se sube a Git)
```powershell
Copy-Item infra\terraform.tfvars.example infra\terraform.tfvars
```
Edita `infra/terraform.tfvars` y completa:
- `task_execution_role_arn` y `task_role_arn`: usa `arn:aws:iam::<TU_ACCOUNT_ID>:role/LabRole` en AWS Academy (o déjalos en `""` en cuenta propia para que Terraform cree el rol IAM).
- `db_password`, `jwt_secret_key`, `internal_api_token` y opcionalmente `groq_api_key`.

### Paso 3. Inicializar, validar y aplicar la infraestructura
```powershell
cd infra
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

### Paso 4. Desplegar imágenes Docker y Frontend React S3
Si dejaste `ec2_build_initial_images = true`, la instancia `portal_data` ya compila las 5 imágenes iniciales y ejecuta `backend/init.sql` automáticamente. Para futuros cambios desde tu equipo (con Docker Desktop abierto):
```powershell
cd ..
.\infra\scripts\deploy.ps1 -OpenGrafanaTunnel
```

### Paso 5. Eliminar todo al terminar (ahorro de créditos)
```powershell
cd infra
terraform destroy
```

---

## 3. Cómo funciona GitOps con Amazon ECS (Sin Kubernetes)

Se cumplen los **4 principios de OpenGitOps** directamente sobre **Amazon ECS Fargate**:

| Principio OpenGitOps | Implementación en Portal del Egresado (AWS ECS) |
| :--- | :--- |
| **1. Declarativo** | Infraestructura en `infra/*.tf` y estado de servicios ECS en `gitops/environments/prod/desired-state.json`. |
| **2. Versionado e Inmutable** | Imágenes etiquetadas con el **Git Commit SHA** (`portal-auth:<sha>`). Rollback instantáneo con `git revert HEAD && git push`. |
| **3. Extraído automáticamente (Pull)** | `portal_data` ejecuta el servicio `portal-gitops-ecs.service` (`reconcile_ecs.py --git-pull --watch 60`) **dentro de la VPC privada** usando `LabInstanceProfile` (sin sacar credenciales IAM). |
| **4. Reconciliado continuamente (Self-Heal)** | Si alguien cambia manualmente las réplicas o la imagen en la consola de ECS (*deriva / OutOfSync*), el agente lo detecta y lo corrige automáticamente al estado declarado en Git (`Synced`). |

### Demostración rápida de GitOps (en vivo)
1. **Despliegue por commit:** Cambia `desired_count` o `image_tag` en `gitops/environments/prod/desired-state.json` y haz `git push`. El agente actualiza ECS automáticamente.
2. **Autocorrección (Self-Heal):** Cambia manualmente en la consola de AWS ECS un servicio fuera de su rango permitido (ej. `desiredCount = 0`). En menos de 60 segundos el reconciliador detecta `OUT_OF_SYNC` y restaura el servicio.
3. **Rollback instantáneo:** Ejecuta `git revert --no-edit HEAD && git push` y ECS vuelve exactamente a la versión anterior.

---

## 4. Cómo pasar a Arquitectura Multi-Cloud (AWS + GCP o AWS + Azure)

Terraform ya expone un **contrato Multi-Cloud** en `infra/outputs.tf` (`multicloud_contract` y `alb_url`). Tienes **dos formas** de desplegar un componente en otra nube (por ejemplo, el Frontend, un microservicio de Analítica/BI o un servicio de IA) conectado al ALB de AWS:

### Opción A — Stack Independiente (Recomendada: estados aislados por nube)
Despliega en **Google Cloud Run** leyendo automáticamente la URL del ALB desde el estado de AWS:
```powershell
cd infra\multicloud\gcp
terraform init
terraform apply -var="gcp_project_id=MI_PROYECTO_GCP" -var="service_name=analytics-edge"
```
O despliega en **Microsoft Azure Container Apps**:
```powershell
cd infra\multicloud\azure
terraform init
terraform apply -var="azure_location=eastus" -var="service_name=analytics-edge"
```

### Opción B — Unificado en un solo `terraform apply`
1. Descomenta el proveedor (`google` o `azurerm`) en `infra/versions.tf` y `infra/providers.tf`.
2. Descomenta el bloque `module "gcp_extension"` o `module "azure_extension"` en `infra/main.tf`.
3. Añade la URL resultante a `extra_cors_origins` en `infra/terraform.tfvars` y ejecuta `terraform apply`.
