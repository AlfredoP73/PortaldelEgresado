#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Despliegue de Aplicación sobre Infraestructura Terraform (AWS ECS Fargate + S3)
# Lee los outputs de infra/ (Terraform), compila y sube las 5 imágenes Docker
# con tag inmutable (Git SHA) + latest, actualiza ECS y sincroniza el Frontend S3.
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
INFRA_DIR="${REPO_ROOT}/infra"

if [ ! -d "${INFRA_DIR}/.terraform" ]; then
  echo "[ERROR] Ejecuta 'terraform init' y 'terraform apply' en infra/ primero."
  exit 1
fi

AWS_REGION="$(terraform -chdir="${INFRA_DIR}" output -raw aws_region)"
AWS_ACCOUNT_ID="$(terraform -chdir="${INFRA_DIR}" output -raw aws_account_id)"
CLUSTER_NAME="$(terraform -chdir="${INFRA_DIR}" output -raw ecs_cluster_name)"
ALB_URL="$(terraform -chdir="${INFRA_DIR}" output -raw alb_url)"
FRONT_BUCKET="$(terraform -chdir="${INFRA_DIR}" output -raw frontend_bucket_name)"
FRONT_URL="$(terraform -chdir="${INFRA_DIR}" output -raw frontend_website_url)"

IMAGE_TAG="${1:-$(git -C "${REPO_ROOT}" rev-parse --short HEAD 2>/dev/null || echo 'latest')}"
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
SERVICES=(auth companies graduates matchmaking dashboard)

echo "=================================================================="
echo " Despliegue App -> ECS Fargate + S3 (Tag inmutable: ${IMAGE_TAG})"
echo "=================================================================="

echo "[1/4] Autenticando Docker en Amazon ECR (${ECR_REGISTRY})..."
aws ecr get-login-password --region "${AWS_REGION}" | docker login --username AWS --password-stdin "${ECR_REGISTRY}"

echo "[2/4] Construyendo y publicando los 5 microservicios en ECR..."
cd "${REPO_ROOT}/backend"
for svc in "${SERVICES[@]}"; do
  REPO_URL="${ECR_REGISTRY}/portal-${svc}"
  echo "  -> Build & Push portal-${svc}:${IMAGE_TAG}"
  docker build --platform linux/amd64 -f "app/${svc}/Dockerfile" \
    -t "${REPO_URL}:${IMAGE_TAG}" \
    -t "${REPO_URL}:latest" .
  docker push "${REPO_URL}:${IMAGE_TAG}"
  docker push "${REPO_URL}:latest"
done

echo "[3/4] Actualizando estado declarativo GitOps y reconciliando ECS..."
python3 - <<PYEOF
import json
from pathlib import Path

p = Path("${REPO_ROOT}/gitops/environments/prod/desired-state.json")
data = json.loads(p.read_text(encoding="utf-8"))
for svc in data["services"].values():
    svc["image_tag"] = "${IMAGE_TAG}"
p.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
PYEOF

python3 "${REPO_ROOT}/gitops/reconcile_ecs.py" --env prod

echo "[4/4] Compilando y sincronizando Frontend React SPA hacia S3 (${FRONT_BUCKET})..."
cd "${REPO_ROOT}/frontend"
[ -d node_modules ] || npm ci --no-audit --no-fund
cat > .env.production <<ENVEOF
VITE_AUTH_URL=${ALB_URL}
VITE_COMPANIES_URL=${ALB_URL}
VITE_GRADUATES_URL=${ALB_URL}
VITE_MATCHMAKING_URL=${ALB_URL}
VITE_DASHBOARD_URL=${ALB_URL}
ENVEOF
npm run build
aws s3 sync dist/ "s3://${FRONT_BUCKET}" --delete --region "${AWS_REGION}"

echo ""
echo "=================================================================="
echo " ¡Despliegue completado!"
echo " Frontend S3: ${FRONT_URL}"
echo " Backend ALB: ${ALB_URL}"
echo " Tag Docker : ${IMAGE_TAG}"
echo "=================================================================="
