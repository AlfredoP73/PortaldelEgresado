#!/usr/bin/env python3
"""
Portal del Egresado UPC — Orquestador Universal Multi-Plataforma (Windows / Linux / macOS)
==========================================================================================
Un único punto de entrada que unifica:
  - Carga automática de credenciales AWS (aws/credentials.ps1, variables de entorno o AWS CLI)
  - Infraestructura como Código con Terraform (infra/ -> AWS Core + Multi-Cloud GCP/Azure)
  - Despliegue de Microservicios (Docker -> ECR con tag SHA inmutable o Remote Builder en EC2)
  - Automatización GitOps para Amazon ECS Fargate (reconciliación y Self-Heal)
  - Compilación y sincronización del Frontend React SPA en Amazon S3 + rutas SPA
  - Vinculación automática de la App Móvil Flutter (mobile_app/.env y api_client.dart)
  - Túnel seguro AWS Systems Manager (SSM) hacia Grafana / Loki sin IP pública

Uso rápido:
  python portal_cloud.py up                      # Despliegue completo (Terraform + GitOps + Frontend + Grafana)
  python portal_cloud.py up --build-local        # Igual, pero construyendo imágenes con Docker local
  python portal_cloud.py app                     # Solo despliega cambios de código (Backend + GitOps + Frontend)
  python portal_cloud.py app --frontend-only     # Solo recompila y sube Frontend React a S3
  python portal_cloud.py gitops                  # Ejecuta reconciliación GitOps sobre ECS (Self-Heal)
  python portal_cloud.py gitops --watch 30       # Modo vigilancia continua (demo GitOps)
  python portal_cloud.py grafana                 # Abre túnel seguro SSM a Grafana (localhost:3000)
  python portal_cloud.py status                  # Verifica estado de ECS, RDS, ALB y S3
  python portal_cloud.py multicloud --provider gcp --action plan
  python portal_cloud.py down                    # Cierra túneles + terraform destroy completo
"""

import argparse
import json
import os
import platform
import re
import secrets
import shutil
import signal
import string
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Dict, List, Optional, Tuple

REPO_ROOT = Path(__file__).resolve().parent
INFRA_DIR = REPO_ROOT / "infra"
AWS_DIR = REPO_ROOT / "aws"
GITOPS_DIR = REPO_ROOT / "gitops"
FRONTEND_DIR = REPO_ROOT / "frontend"
BACKEND_DIR = REPO_ROOT / "backend"
MOBILE_DIR = REPO_ROOT / "mobile_app"
PID_FILE = AWS_DIR / ".tunnel_grafana.pid"

IS_WINDOWS = platform.system().lower().startswith("win")
SERVICES = ["auth", "companies", "graduates", "matchmaking", "dashboard"]
SPA_ROUTES = [
    "companies", "profile", "projects", "directory", "events", "messages",
    "admin/dashboard", "admin/settings", "admin/graduates", "admin/applications",
    "admin/sectors", "admin/cities", "admin/programs", "admin/users",
    "admin/matchmaking", "admin/analytics", "cohorts", "copilot",
    "company-copilot", "company/dashboard", "graduate/dashboard", "job-offers",
    "kanban", "jobs", "login", "account", "privacy-settings", "mantenimiento",
]


class Colors:
    CYAN = "\033[96m"
    GREEN = "\033[92m"
    YELLOW = "\033[93m"
    RED = "\033[91m"
    GRAY = "\033[90m"
    RESET = "\033[0m"


def banner(msg: str) -> None:
    print(f"\n{Colors.CYAN}{'=' * 72}\n {msg}\n{'=' * 72}{Colors.RESET}", flush=True)


def info(msg: str) -> None:
    print(f"{Colors.GREEN}[OK]{Colors.RESET} {msg}", flush=True)


def step(msg: str) -> None:
    print(f"{Colors.YELLOW}[PASO]{Colors.RESET} {msg}", flush=True)


def warn(msg: str) -> None:
    print(f"{Colors.YELLOW}[AVISO]{Colors.RESET} {msg}", flush=True)


def fail(msg: str, code: int = 1) -> None:
    print(f"{Colors.RED}[ERROR]{Colors.RESET} {msg}", file=sys.stderr, flush=True)
    sys.exit(code)


def resolve_bin(name: str) -> str:
    """Resuelve ejecutables en Windows (.cmd/.exe) y Linux/macOS."""
    found = shutil.which(name)
    if found:
        return found
    if IS_WINDOWS:
        for ext in (".exe", ".cmd", ".bat"):
            cand = shutil.which(name + ext)
            if cand:
                return cand
    return name


def run(
    cmd: List[str],
    cwd: Optional[Path] = None,
    env: Optional[Dict[str, str]] = None,
    capture: bool = False,
    check: bool = True,
    input_text: Optional[str] = None,
) -> subprocess.CompletedProcess:
    resolved = [resolve_bin(cmd[0])] + cmd[1:]
    proc = subprocess.run(
        resolved,
        cwd=str(cwd) if cwd else None,
        env=env or os.environ.copy(),
        capture_output=capture,
        text=True,
        encoding="utf-8",
        errors="replace",
        input=input_text,
    )
    if check and proc.returncode != 0:
        err_msg = (proc.stderr or proc.stdout or "").strip() if capture else f"código {proc.returncode}"
        fail(f"Falló el comando: {' '.join(cmd)}\n{err_msg}", proc.returncode)
    return proc


def ensure_ssm_plugin_in_path(env: Dict[str, str]) -> None:
    if IS_WINDOWS:
        ssm_dir = r"C:\Program Files\Amazon\SessionManagerPlugin\bin"
        if Path(ssm_dir).exists() and ssm_dir.lower() not in env.get("PATH", "").lower():
            env["PATH"] = f"{ssm_dir};{env.get('PATH', '')}"


def parse_env_file(path: Path) -> Dict[str, str]:
    values: Dict[str, str] = {}
    if not path.exists():
        return values
    for line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        # Soporta formato .env (KEY=VAL) y formato PowerShell ($env:KEY = "VAL")
        m_ps = re.match(r"^\$env:([A-Za-z0-9_]+)\s*=\s*(.+)$", line)
        if m_ps:
            k, v = m_ps.group(1), m_ps.group(2).strip().strip('"').strip("'")
            values[k] = v
            continue
        m_env = re.match(r"^(?:export\s+)?([A-Za-z0-9_]+)\s*=\s*(.+)$", line)
        if m_env:
            k, v = m_env.group(1), m_env.group(2).strip().strip('"').strip("'")
            values[k] = v
    return values


def load_runtime_env() -> Dict[str, str]:
    """Carga variables desde .env y aws/credentials.ps1 sin pisar overrides del sistema."""
    env = os.environ.copy()
    ensure_ssm_plugin_in_path(env)

    # 1. Cargar .env raíz (para GROQ_API_KEY, modelos, etc.)
    for k, v in parse_env_file(REPO_ROOT / ".env").items():
        if k not in env or not env[k]:
            env[k] = v

    # 2. Cargar aws/credentials.ps1 (o aws/credentials.sh / aws/.env) si existe
    for cred_file in (AWS_DIR / "credentials.ps1", AWS_DIR / "credentials.sh", AWS_DIR / "credentials.env"):
        creds = parse_env_file(cred_file)
        for k, v in creds.items():
            if k.startswith("AWS_") and v:
                env[k] = v

    env.setdefault("AWS_DEFAULT_REGION", "us-east-1")
    return env


def verify_aws_credentials(env: Dict[str, str]) -> str:
    step("Validando credenciales de AWS...")
    res = run(["aws", "sts", "get-caller-identity", "--output", "json"], env=env, capture=True, check=False)
    if res.returncode != 0:
        fail(
            "No se pudieron validar las credenciales AWS.\n"
            "  - En AWS Academy Learner Lab: actualiza aws/credentials.ps1 (o exporta AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY y AWS_SESSION_TOKEN).\n"
            "  - En cuenta propia: ejecuta 'aws configure'.\n"
            f"Detalle: {res.stderr.strip()}"
        )
    data = json.loads(res.stdout)
    account_id = data["Account"]
    arn = data["Arn"]

    # Verificar que las credenciales de Learner Lab no estén revocadas (voc-cancel-cred)
    vpc_test = run(["aws", "ec2", "describe-vpcs", "--max-items", "1"], env=env, capture=True, check=False)
    if vpc_test.returncode != 0 or "voc-cancel-cred" in (vpc_test.stderr or ""):
        fail("Tu sesión de AWS Learner Lab caducó o está detenida. Inicia el Lab y renueva aws/credentials.ps1.")

    info(f"Autenticado en AWS | Cuenta: {account_id} | Identidad: {arn}")
    return account_id


def random_alnum(length: int) -> str:
    alphabet = string.ascii_letters + string.digits
    return "".join(secrets.choice(alphabet) for _ in range(length))


def ensure_tfvars(account_id: str, env: Dict[str, str], own_account: bool = False) -> Path:
    """Crea o completa infra/terraform.tfvars (ignorado por Git) de forma segura."""
    tfvars = INFRA_DIR / "terraform.tfvars"
    role_arn = "" if own_account else f"arn:aws:iam::{account_id}:role/LabRole"
    instance_profile = "" if own_account else "LabInstanceProfile"
    groq_key = env.get("GROQ_API_KEY", "")
    groq_model = env.get("GROQ_MODEL", "openai/gpt-oss-120b")
    groq_fast = env.get("GROQ_FAST_MODEL", "openai/gpt-oss-20b")

    if not tfvars.exists():
        step("Generando infra/terraform.tfvars automáticamente (archivo local ignorado por Git)...")
        content = f'''# Generado automáticamente por portal_cloud.py (NO subir a Git)
aws_region   = "{env.get('AWS_DEFAULT_REGION', 'us-east-1')}"
project_name = "portal"
environment  = "prod"

task_execution_role_arn   = "{role_arn}"
task_role_arn             = "{role_arn}"
ec2_instance_profile_name = "{instance_profile}"

db_password        = "Portal{random_alnum(14)}"
db_multi_az        = true
jwt_secret_key     = "{random_alnum(40)}"
internal_api_token = "{random_alnum(32)}"

groq_api_key    = "{groq_key}"
groq_model      = "{groq_model}"
groq_fast_model = "{groq_fast}"

ec2_build_initial_images = true
enable_gitops_pull_agent = true
'''
        tfvars.write_text(content, encoding="utf-8")
        info(f"Archivo creado: {tfvars}")
        return tfvars

    # Si ya existe pero conserva REEMPLAZA_ACCOUNT_ID, sustituirlo automáticamente
    text = tfvars.read_text(encoding="utf-8")
    updated = text
    if "REEMPLAZA_ACCOUNT_ID" in updated:
        updated = updated.replace("REEMPLAZA_ACCOUNT_ID", account_id)
    if "REEMPLAZA_CON_CLAVE_SEGURA" in updated:
        updated = updated.replace("REEMPLAZA_CON_CLAVE_SEGURA", f"Portal{random_alnum(14)}")
    if "REEMPLAZA_CON_CLAVE_JWT_MINIMO_32_CARACTERES" in updated:
        updated = updated.replace("REEMPLAZA_CON_CLAVE_JWT_MINIMO_32_CARACTERES", random_alnum(40))
    if "REEMPLAZA_CON_TOKEN_INTERNO_MICROSERVICIOS" in updated:
        updated = updated.replace("REEMPLAZA_CON_TOKEN_INTERNO_MICROSERVICIOS", random_alnum(32))
    if groq_key and re.search(r'^groq_api_key\s*=\s*""', updated, flags=re.MULTILINE):
        updated = re.sub(r'^groq_api_key\s*=\s*""', f'groq_api_key = "{groq_key}"', updated, flags=re.MULTILINE)

    if updated != text:
        tfvars.write_text(updated, encoding="utf-8")
        info("Placeholders de infra/terraform.tfvars actualizados con tu cuenta AWS y .env.")
    return tfvars


def get_tf_outputs(env: Dict[str, str]) -> Dict[str, object]:
    res = run(["terraform", f"-chdir={INFRA_DIR}", "output", "-json"], env=env, capture=True)
    raw = json.loads(res.stdout or "{}")
    return {k: v.get("value") for k, v in raw.items()}


def stop_grafana_tunnel() -> None:
    """Cierra limpiamente cualquier túnel SSM previo en Windows, Linux o macOS."""
    if PID_FILE.exists():
        pid_text = PID_FILE.read_text(encoding="utf-8", errors="ignore").strip()
        if pid_text.isdigit():
            pid = int(pid_text)
            try:
                if IS_WINDOWS:
                    subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], capture_output=True)
                else:
                    os.kill(pid, signal.SIGTERM)
                info(f"Túnel SSM anterior (PID {pid}) detenido.")
            except Exception:
                pass
        PID_FILE.unlink(missing_ok=True)


def start_grafana_tunnel(env: Dict[str, str], local_port: int = 3000, remote_port: int = 3000, background: bool = False) -> None:
    stop_grafana_tunnel()
    region = env.get("AWS_DEFAULT_REGION", "us-east-1")
    res = run(
        [
            "aws", "ec2", "describe-instances",
            "--region", region,
            "--filters", "Name=tag:Name,Values=portal_data", "Name=instance-state-name,Values=running",
            "--query", "Reservations[0].Instances[0].InstanceId",
            "--output", "text",
        ],
        env=env,
        capture=True,
        check=False,
    )
    instance_id = (res.stdout or "").strip()
    if not instance_id or instance_id == "None":
        warn("No se encontró la instancia 'portal_data' en ejecución para abrir el túnel SSM.")
        return

    cmd = [
        resolve_bin("aws"), "ssm", "start-session",
        "--region", region,
        "--target", instance_id,
        "--document-name", "AWS-StartPortForwardingSession",
        "--parameters", f"portNumber=[{remote_port}],localPortNumber=[{local_port}]",
    ]

    if background:
        step(f"Abriendo túnel seguro SSM en segundo plano: localhost:{local_port} -> {instance_id}:{remote_port}")
        if IS_WINDOWS:
            proc = subprocess.Popen(
                cmd,
                env=env,
                creationflags=subprocess.CREATE_NEW_CONSOLE,
            )
        else:
            proc = subprocess.Popen(
                cmd,
                env=env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        PID_FILE.write_text(str(proc.pid), encoding="utf-8")
        info(f"Túnel Grafana activo (PID {proc.pid}) -> http://localhost:{local_port} (admin / admin)")
    else:
        banner(f"Túnel SSM Activo: http://localhost:{local_port} -> {instance_id}:{remote_port}")
        print("Credenciales Grafana: admin / admin | Presiona Ctrl+C para cerrar.\n", flush=True)
        try:
            subprocess.run(cmd, env=env)
        except KeyboardInterrupt:
            print("\nTúnel cerrado por el usuario.")


def get_git_short_sha() -> str:
    res = run(["git", "rev-parse", "--short", "HEAD"], cwd=REPO_ROOT, capture=True, check=False)
    return res.stdout.strip() if res.returncode == 0 and res.stdout.strip() else "latest"


def build_and_push_backend_local(env: Dict[str, str], outputs: Dict[str, object], tag: str) -> None:
    region = str(outputs["aws_region"])
    account_id = str(outputs["aws_account_id"])
    registry = f"{account_id}.dkr.ecr.{region}.amazonaws.com"

    step(f"Iniciando sesión Docker en Amazon ECR ({registry})...")
    pwd_res = run(["aws", "ecr", "get-login-password", "--region", region], env=env, capture=True)
    run(["docker", "login", "--username", "AWS", "--password-stdin", registry], env=env, input_text=pwd_res.stdout)

    for svc in SERVICES:
        repo_url = f"{registry}/portal-{svc}"
        step(f"Compilando y publicando portal-{svc}:{tag} ...")
        run(
            [
                "docker", "build", "--platform", "linux/amd64",
                "-f", f"app/{svc}/Dockerfile",
                "-t", f"{repo_url}:{tag}",
                "-t", f"{repo_url}:latest",
                ".",
            ],
            cwd=BACKEND_DIR,
            env=env,
        )
        run(["docker", "push", f"{repo_url}:{tag}"], env=env)
        run(["docker", "push", f"{repo_url}:latest"], env=env)
    info(f"Los 5 microservicios fueron publicados en ECR con tag inmutable '{tag}'.")


def wait_for_ecr_images(env: Dict[str, str], region: str, timeout_sec: int = 900) -> None:
    step("Esperando a que portal_data termine de subir las 5 imágenes iniciales a ECR...")
    start = time.time()
    pending = [f"portal-{s}" for s in SERVICES]
    while pending and (time.time() - start) < timeout_sec:
        still_pending = []
        for repo in pending:
            res = run(
                ["aws", "ecr", "describe-images", "--region", region, "--repository-name", repo, "--query", "imageDetails[*].imageTags", "--output", "text"],
                env=env,
                capture=True,
                check=False,
            )
            if res.returncode == 0 and "latest" in (res.stdout or ""):
                info(f"Imagen lista en ECR: {repo}:latest")
            else:
                still_pending.append(repo)
        pending = still_pending
        if pending:
            print(f"  -> Pendientes: {', '.join(pending)} (revisando en 15s)...", flush=True)
            time.sleep(15)
    if pending:
        warn(f"Tiempo agotado esperando imágenes en ECR: {', '.join(pending)}. Revisa /var/log/user-data.log en portal_data vía SSM.")


def update_gitops_manifest_tag(tag: str) -> None:
    state_path = GITOPS_DIR / "environments" / "prod" / "desired-state.json"
    data = json.loads(state_path.read_text(encoding="utf-8"))
    for svc_cfg in data["services"].values():
        svc_cfg["image_tag"] = tag
    state_path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    info(f"Manifiesto GitOps actualizado a image_tag='{tag}'.")


def reconcile_gitops(env: Dict[str, str], dry_run: bool = False, watch: int = 0, git_pull: bool = False) -> None:
    step("Ejecutando reconciliador GitOps sobre Amazon ECS Fargate...")
    cmd = [sys.executable, str(GITOPS_DIR / "reconcile_ecs.py"), "--env", "prod"]
    if dry_run:
        cmd.append("--dry-run")
    if git_pull:
        cmd.append("--git-pull")
    if watch > 0:
        cmd += ["--watch", str(watch)]
    run(cmd, cwd=REPO_ROOT, env=env)


def deploy_frontend_s3(env: Dict[str, str], outputs: Dict[str, object]) -> None:
    region = str(outputs["aws_region"])
    alb_url = str(outputs["alb_url"])
    front_bucket = str(outputs["frontend_bucket_name"])

    step(f"Compilando Frontend React SPA apuntando a {alb_url}...")
    if not (FRONTEND_DIR / "node_modules").exists():
        run(["npm", "ci", "--no-audit", "--no-fund"], cwd=FRONTEND_DIR, env=env)

    env_prod = (
        f"VITE_AUTH_URL={alb_url}\n"
        f"VITE_COMPANIES_URL={alb_url}\n"
        f"VITE_GRADUATES_URL={alb_url}\n"
        f"VITE_MATCHMAKING_URL={alb_url}\n"
        f"VITE_DASHBOARD_URL={alb_url}\n"
    )
    (FRONTEND_DIR / ".env.production").write_text(env_prod, encoding="utf-8")
    run(["npm", "run", "build"], cwd=FRONTEND_DIR, env=env)

    step(f"Sincronizando frontend/dist hacia s3://{front_bucket}...")
    run(["aws", "s3", "sync", "dist", f"s3://{front_bucket}", "--delete", "--region", region], cwd=FRONTEND_DIR, env=env)

    step("Configurando rutas SPA en S3 (evitar 404 en recargas directas)...")
    for route in SPA_ROUTES:
        run(
            [
                "aws", "s3", "cp", "dist/index.html", f"s3://{front_bucket}/{route}",
                "--content-type", "text/html", "--region", region,
            ],
            cwd=FRONTEND_DIR,
            env=env,
            capture=True,
        )
    info(f"Frontend desplegado en {outputs['frontend_website_url']}")


def sync_mobile_config(outputs: Dict[str, object]) -> None:
    alb_dns = str(outputs["alb_dns_name"])
    alb_url = str(outputs["alb_url"])

    if MOBILE_DIR.exists():
        env_text = (
            "# Generado automáticamente por portal_cloud.py (Terraform + ECS Fargate)\n"
            "DEPLOY_ARCHITECTURE=ARCH2_ECS_MICROSERVICES\n"
            f"ECS_CLUSTER={outputs['ecs_cluster_name']}\n"
            f"ECS_ALB_DNS={alb_dns}\n"
            f"API_BASE_URL={alb_url}/api\n"
            f"AUTH_URL={alb_url}\n"
            f"GRADUATES_URL={alb_url}\n"
            f"COMPANIES_URL={alb_url}\n"
            f"MATCHMAKING_URL={alb_url}\n"
            f"DASHBOARD_URL={alb_url}\n"
        )
        (MOBILE_DIR / ".env").write_text(env_text, encoding="utf-8")

        api_dart = MOBILE_DIR / "lib" / "core" / "network" / "api_client.dart"
        if api_dart.exists():
            content = api_dart.read_text(encoding="utf-8")
            content = re.sub(r"static const String activeArchitecture = '[^']*';", "static const String activeArchitecture = 'ARCH2_ECS_MICROSERVICES';", content)
            for field in ("deployedHost", "authServiceHost", "graduatesServiceHost", "companiesServiceHost", "matchmakingServiceHost", "dashboardServiceHost"):
                content = re.sub(rf"static const String {field} = '[^']*';", f"static const String {field} = '{alb_url}';", content)
            api_dart.write_text(content, encoding="utf-8")
        info(f"App Móvil Flutter vinculada a {alb_url}")


def wait_for_backend_health(alb_url: str, max_attempts: int = 16) -> None:
    step(f"Verificando disponibilidad HTTP del ALB ({alb_url}/api/auth/login)...")
    for i in range(1, max_attempts + 1):
        try:
            req = urllib.request.Request(f"{alb_url}/api/auth/login", method="GET")
            with urllib.request.urlopen(req, timeout=6) as resp:
                if resp.status < 500:
                    info(f"Backend respondiendo correctamente (HTTP {resp.status}).")
                    return
        except urllib.error.HTTPError as e:
            if 400 <= e.code < 500:
                info(f"Backend ECS Fargate activo y respondiendo (HTTP {e.code} esperado en GET /login).")
                return
        except Exception:
            pass
        print(f"  -> Intento {i}/{max_attempts}: esperando registro de tareas Fargate en el ALB (15s)...", flush=True)
        time.sleep(15)
    warn("El ALB aún está registrando tareas Fargate; dale 1-2 minutos más.")


# =============================================================================
# Comandos CLI
# =============================================================================

def cmd_up(args: argparse.Namespace) -> None:
    banner("PORTAL DEL EGRESADO UPC — DESPLIEGUE COMPLETO (Terraform + GitOps + S3)")
    env = load_runtime_env()
    account_id = verify_aws_credentials(env)
    ensure_tfvars(account_id, env, own_account=args.own_account)

    step("[1/5] Inicializando y validando Terraform (infra/)...")
    run(["terraform", f"-chdir={INFRA_DIR}", "init", "-input=false"], env=env)
    run(["terraform", f"-chdir={INFRA_DIR}", "validate"], env=env)

    extra_vars = []
    if args.build_local:
        extra_vars += ["-var", "ec2_build_initial_images=false"]

    step("[2/5] Aplicando infraestructura IaC en AWS (VPC, RDS, ALB, ECR, ECS, S3, portal_data)...")
    run(["terraform", f"-chdir={INFRA_DIR}", "plan", "-out=tfplan", "-input=false"] + extra_vars, env=env)
    run(["terraform", f"-chdir={INFRA_DIR}", "apply", "-auto-approve", "tfplan"], env=env)

    outputs = get_tf_outputs(env)
    region = str(outputs["aws_region"])

    step("[3/5] Publicando / verificando imágenes Docker en Amazon ECR + GitOps ECS...")
    if args.build_local:
        tag = get_git_short_sha()
        build_and_push_backend_local(env, outputs, tag)
        update_gitops_manifest_tag(tag)
    else:
        wait_for_ecr_images(env, region)

    reconcile_gitops(env)

    step("[4/5] Compilando y subiendo Frontend React a S3 + actualizando App Móvil...")
    deploy_frontend_s3(env, outputs)
    sync_mobile_config(outputs)

    step("[5/5] Verificando salud del sistema y abriendo túnel Grafana...")
    wait_for_backend_health(str(outputs["alb_url"]))
    if not args.no_grafana:
        start_grafana_tunnel(env, background=True)

    banner("¡DESPLIEGUE COMPLETADO CON ÉXITO!")
    print(f"  Frontend Web (S3) : {outputs['frontend_website_url']}")
    print(f"  Backend API (ALB) : {outputs['alb_url']}")
    print(f"  RDS PostgreSQL    : {outputs['rds_endpoint']}")
    print(f"  EC2 portal_data   : {outputs['portal_data_instance_id']} ({outputs['portal_data_private_ip']})")
    print("  Grafana (SSM)     : http://localhost:3000  (admin / admin)")


def cmd_app(args: argparse.Namespace) -> None:
    banner("DESPLIEGUE DE APLICACIÓN (ECR + GitOps ECS + Frontend S3)")
    env = load_runtime_env()
    verify_aws_credentials(env)
    outputs = get_tf_outputs(env)

    if not args.frontend_only:
        tag = args.tag or get_git_short_sha()
        build_and_push_backend_local(env, outputs, tag)
        update_gitops_manifest_tag(tag)
        reconcile_gitops(env)

    if not args.backend_only:
        deploy_frontend_s3(env, outputs)
        sync_mobile_config(outputs)

    if args.grafana:
        start_grafana_tunnel(env, background=True)


def cmd_down(args: argparse.Namespace) -> None:
    banner("DESTRUCCIÓN COMPLETA DE INFRAESTRUCTURA (Túneles + Terraform Destroy)")
    stop_grafana_tunnel()
    env = load_runtime_env()
    verify_aws_credentials(env)

    step("Ejecutando terraform destroy en infra/...")
    run(["terraform", f"-chdir={INFRA_DIR}", "destroy", "-auto-approve", "-input=false"], env=env)
    info("Todos los recursos gestionados por Terraform fueron eliminados correctamente.")


def cmd_gitops(args: argparse.Namespace) -> None:
    banner("GITOPS RECONCILE — AMAZON ECS FARGATE")
    env = load_runtime_env()
    verify_aws_credentials(env)
    reconcile_gitops(env, dry_run=args.dry_run, watch=args.watch, git_pull=args.git_pull)


def cmd_grafana(args: argparse.Namespace) -> None:
    env = load_runtime_env()
    verify_aws_credentials(env)
    start_grafana_tunnel(env, local_port=args.local_port, remote_port=args.remote_port, background=args.background)


def cmd_status(args: argparse.Namespace) -> None:
    banner("ESTADO ACTUAL DE LA INFRAESTRUCTURA")
    env = load_runtime_env()
    verify_aws_credentials(env)
    outputs = get_tf_outputs(env)
    region = str(outputs.get("aws_region", "us-east-1"))
    cluster = str(outputs.get("ecs_cluster_name", "portal-cluster"))

    print(f"  Frontend S3 : {outputs.get('frontend_website_url')}")
    print(f"  Backend ALB : {outputs.get('alb_url')}")
    print(f"  RDS Endpoint: {outputs.get('rds_endpoint')}")
    print(f"  portal_data : {outputs.get('portal_data_instance_id')} ({outputs.get('portal_data_private_ip')})\n")

    svc_names = [f"svc-portal-{s}" for s in SERVICES]
    run(
        [
            "aws", "ecs", "describe-services", "--region", region,
            "--cluster", cluster, "--services", *svc_names,
            "--query", "services[].{Servicio:serviceName,Deseadas:desiredCount,Activas:runningCount,Estado:status}",
            "--output", "table",
        ],
        env=env,
        check=False,
    )


def cmd_multicloud(args: argparse.Namespace) -> None:
    stack_dir = INFRA_DIR / "multicloud" / args.provider
    banner(f"MULTI-CLOUD TERRAFORM ({args.provider.upper()} — {args.action.upper()})")
    env = load_runtime_env()
    run(["terraform", f"-chdir={stack_dir}", "init", "-input=false"], env=env)
    run(["terraform", f"-chdir={stack_dir}", "validate"], env=env)

    extra = []
    for item in args.var or []:
        extra += ["-var", item]

    if args.action == "plan":
        run(["terraform", f"-chdir={stack_dir}", "plan"] + extra, env=env)
    elif args.action == "apply":
        run(["terraform", f"-chdir={stack_dir}", "apply", "-auto-approve"] + extra, env=env)
    elif args.action == "destroy":
        run(["terraform", f"-chdir={stack_dir}", "destroy", "-auto-approve"] + extra, env=env)


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description="CLI Universal (Windows/Linux/macOS) para Terraform + GitOps ECS + Multi-Cloud"
    )
    sub = p.add_subparsers(dest="command", required=True)

    p_up = sub.add_parser("up", help="Despliegue completo: credenciales + Terraform + ECR/GitOps + Frontend S3 + Grafana")
    p_up.add_argument("--build-local", action="store_true", help="Construye las 5 imágenes con Docker local en lugar de portal_data")
    p_up.add_argument("--own-account", action="store_true", help="Cuenta propia fuera de AWS Academy (Terraform crea rol IAM)")
    p_up.add_argument("--no-grafana", action="store_true", help="No abrir el túnel SSM de Grafana al finalizar")
    p_up.set_defaults(func=cmd_up)

    p_app = sub.add_parser("app", help="Despliega solo cambios de código (Backend ECR + GitOps + Frontend S3)")
    p_app.add_argument("--tag", default="", help="Tag personalizado (por defecto: Git commit SHA corto)")
    p_app.add_argument("--frontend-only", action="store_true", help="Solo compila y sincroniza Frontend React a S3")
    p_app.add_argument("--backend-only", action="store_true", help="Solo compila/publica Backend y reconcilia ECS")
    p_app.add_argument("--grafana", action="store_true", help="Abrir túnel Grafana al terminar")
    p_app.set_defaults(func=cmd_app)

    p_down = sub.add_parser("down", help="Cierra túneles locales y ejecuta terraform destroy completo")
    p_down.set_defaults(func=cmd_down)

    p_gitops = sub.add_parser("gitops", help="Ejecuta el reconciliador GitOps para Amazon ECS")
    p_gitops.add_argument("--dry-run", action="store_true", help="Solo detecta deriva sin modificar ECS")
    p_gitops.add_argument("--git-pull", action="store_true", help="Sincroniza git origin/main antes de reconciliar")
    p_gitops.add_argument("--watch", type=int, default=0, help="Reconciliación continua cada N segundos")
    p_gitops.set_defaults(func=cmd_gitops)

    p_graf = sub.add_parser("grafana", help="Abre el túnel seguro AWS SSM hacia Grafana (3000) o Loki (3100)")
    p_graf.add_argument("--local-port", type=int, default=3000)
    p_graf.add_argument("--remote-port", type=int, default=3000)
    p_graf.add_argument("--background", action="store_true")
    p_graf.set_defaults(func=cmd_grafana)

    p_st = sub.add_parser("status", help="Muestra URLs y estado en vivo de ECS/RDS")
    p_st.set_defaults(func=cmd_status)

    p_mc = sub.add_parser("multicloud", help="Gestiona el stack secundario Multi-Cloud (GCP / Azure)")
    p_mc.add_argument("--provider", choices=["gcp", "azure"], required=True)
    p_mc.add_argument("--action", choices=["validate", "plan", "apply", "destroy"], default="plan")
    p_mc.add_argument("--var", action="append", help="Variable extra para Terraform, ej. --var gcp_project_id=mi-proj")
    p_mc.set_defaults(func=cmd_multicloud)

    return p


def main() -> None:
    parser = build_parser()
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
