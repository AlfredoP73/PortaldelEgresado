# ==============================================================================
# Despliegue de Aplicación sobre Infraestructura Terraform (Windows PowerShell)
# Lee los outputs de infra/, construye y publica imágenes en ECR (tag Git SHA),
# reconcilia ECS mediante el motor GitOps y despliega el Frontend React en S3.
# ==============================================================================

param(
    [string]$ImageTag = "",
    [switch]$SkipBackendBuild,
    [switch]$OpenGrafanaTunnel
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path "$PSScriptRoot\..\..").Path
$InfraDir = Join-Path $RepoRoot "infra"

# Cargar credenciales AWS Learner Lab si existen
$CredsFile = Join-Path $RepoRoot "aws\credentials.ps1"
if (Test-Path $CredsFile) { . $CredsFile }

if (-not (Test-Path (Join-Path $InfraDir ".terraform"))) {
    Write-Host "[ERROR] Ejecuta 'terraform init' y 'terraform apply' dentro de infra/ primero." -ForegroundColor Red
    exit 1
}

$AwsRegion    = (terraform -chdir="$InfraDir" output -raw aws_region).Trim()
$AwsAccountId = (terraform -chdir="$InfraDir" output -raw aws_account_id).Trim()
$AlbUrl       = (terraform -chdir="$InfraDir" output -raw alb_url).Trim()
$FrontBucket  = (terraform -chdir="$InfraDir" output -raw frontend_bucket_name).Trim()
$FrontUrl     = (terraform -chdir="$InfraDir" output -raw frontend_website_url).Trim()

if (-not $ImageTag) {
    $GitSha = (git -C $RepoRoot rev-parse --short HEAD 2>$null)
    $ImageTag = if ($GitSha) { $GitSha.Trim() } else { "latest" }
}

$EcrRegistry = "${AwsAccountId}.dkr.ecr.${AwsRegion}.amazonaws.com"
$Services    = @("auth", "companies", "graduates", "matchmaking", "dashboard")

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host " Despliegue App sobre Terraform IaC (Tag: $ImageTag)" -ForegroundColor Green
Write-Host "==================================================================" -ForegroundColor Cyan

if (-not $SkipBackendBuild) {
    Write-Host "[1/4] Iniciando sesión en Amazon ECR ($EcrRegistry)..." -ForegroundColor Yellow
    aws ecr get-login-password --region $AwsRegion | docker login --username AWS --password-stdin $EcrRegistry

    Write-Host "[2/4] Construyendo y publicando los 5 microservicios..." -ForegroundColor Yellow
    Push-Location (Join-Path $RepoRoot "backend")
    try {
        foreach ($svc in $Services) {
            $repoUrl = "${EcrRegistry}/portal-${svc}"
            Write-Host "  -> Build & Push portal-${svc}:${ImageTag}" -ForegroundColor Cyan
            docker build --platform linux/amd64 -f "app/${svc}/Dockerfile" `
                -t "${repoUrl}:${ImageTag}" `
                -t "${repoUrl}:latest" .
            docker push "${repoUrl}:${ImageTag}"
            docker push "${repoUrl}:latest"
        }
    } finally {
        Pop-Location
    }

    Write-Host "[3/4] Actualizando manifiesto GitOps y reconciliando Amazon ECS..." -ForegroundColor Yellow
    $StatePath = Join-Path $RepoRoot "gitops\environments\prod\desired-state.json"
    $StateObj  = Get-Content $StatePath -Raw | ConvertFrom-Json
    foreach ($svc in $Services) {
        $StateObj.services.$svc.image_tag = $ImageTag
    }
    $StateObj | ConvertTo-Json -Depth 10 | Set-Content -Path $StatePath -Encoding UTF8
    python (Join-Path $RepoRoot "gitops\reconcile_ecs.py") --env prod
}

Write-Host "[4/4] Compilando y sincronizando Frontend React SPA hacia S3 ($FrontBucket)..." -ForegroundColor Yellow
Push-Location (Join-Path $RepoRoot "frontend")
try {
    if (-not (Test-Path "node_modules")) { npm ci --no-audit --no-fund }
    @"
VITE_AUTH_URL=$AlbUrl
VITE_COMPANIES_URL=$AlbUrl
VITE_GRADUATES_URL=$AlbUrl
VITE_MATCHMAKING_URL=$AlbUrl
VITE_DASHBOARD_URL=$AlbUrl
"@ | Set-Content -Path ".env.production" -Encoding UTF8
    npm run build
    aws s3 sync "dist" "s3://$FrontBucket" --delete --region $AwsRegion | Out-Null

    # Copiar index.html a rutas SPA conocidas para evitar 404 en recarga directa
    $SpaRoutes = @(
        'companies', 'profile', 'projects', 'directory', 'events', 'messages', 'admin/dashboard',
        'admin/settings', 'admin/graduates', 'admin/applications', 'admin/sectors', 'admin/cities',
        'admin/programs', 'admin/users', 'admin/matchmaking', 'admin/analytics', 'cohorts',
        'copilot', 'company-copilot', 'company/dashboard', 'graduate/dashboard', 'job-offers',
        'kanban', 'jobs', 'login', 'account', 'privacy-settings', 'mantenimiento'
    )
    foreach ($route in $SpaRoutes) {
        aws s3 cp "dist/index.html" "s3://$FrontBucket/$route" --content-type "text/html" --region $AwsRegion | Out-Null
    }
} finally {
    Pop-Location
}

if ($OpenGrafanaTunnel -and (Test-Path (Join-Path $RepoRoot "aws\tunnel_grafana.ps1"))) {
    Start-Process powershell -ArgumentList "-NoExit -ExecutionPolicy Bypass -Command & '$(Join-Path $RepoRoot 'aws\tunnel_grafana.ps1')'"
}

Write-Host "`n==================================================================" -ForegroundColor Cyan
Write-Host " Despliegue finalizado con éxito" -ForegroundColor Green
Write-Host " Frontend S3 : $FrontUrl" -ForegroundColor Yellow
Write-Host " Backend ALB : $AlbUrl" -ForegroundColor Cyan
Write-Host " Tag Docker  : $ImageTag" -ForegroundColor DarkGray
Write-Host "==================================================================" -ForegroundColor Cyan
