#!/usr/bin/env python3
"""
Agente Reconciliador GitOps + Auto-Build Pull para Amazon ECS Fargate (Sin Kubernetes).
Implementa los 4 principios de OpenGitOps sobre AWS ECS usando LabInstanceProfile (IMDS):
  1. Declarativo: Lee el estado deseado desde gitops/environments/<env>/desired-state.json
  2. Versionado e Inmutable: Despliega exactamente el image_tag declarado en Git (permite git revert).
  3. Extraído automáticamente (Pull): Con --git-pull --auto-build --watch 60, corre dentro de la VPC
     (portal_data) sin exponer credenciales IAM hacia GitHub.
  4. Reconciliado continuamente (Self-Heal): Detecta deriva (OutOfSync) en imágenes o réplicas
     y corrige automáticamente el servicio en Amazon ECS.

Además, con --auto-build:
  - Cuando detecta un nuevo commit en GitHub que modifica backend/ o frontend/:
    * Compila SOLO los microservicios afectados y los sube a Amazon ECR (:<sha> y :latest).
    * Fuerza rolling update en Amazon ECS Fargate.
    * Si cambió frontend/, compila React en un contenedor node:20-alpine y sincroniza S3.

Uso:
  python gitops/reconcile_ecs.py --env prod
  python gitops/reconcile_ecs.py --env prod --dry-run
  python gitops/reconcile_ecs.py --env prod --git-pull --auto-build --watch 60
"""

import argparse
import json
import os
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

REPO_ROOT = Path(__file__).resolve().parent.parent
ALL_SERVICES = ["auth", "companies", "graduates", "matchmaking", "dashboard"]
SPA_ROUTES = [
    "companies", "profile", "projects", "directory", "events", "messages",
    "admin/dashboard", "admin/settings", "admin/graduates", "admin/applications",
    "admin/sectors", "admin/cities", "admin/programs", "admin/users",
    "admin/matchmaking", "admin/analytics", "cohorts", "copilot",
    "company-copilot", "company/dashboard", "graduate/dashboard", "job-offers",
    "kanban", "jobs", "login", "account", "privacy-settings", "mantenimiento",
]


def log(level: str, message: str) -> None:
    ts = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    print(f"[{ts}] [{level}] {message}", flush=True)


def run_cmd(cmd: List[str], cwd: Optional[Path] = None, input_text: Optional[str] = None) -> Tuple[int, str, str]:
    proc = subprocess.run(
        cmd,
        cwd=str(cwd) if cwd else None,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        input=input_text,
    )
    return proc.returncode, proc.stdout.strip(), proc.stderr.strip()


def aws_json(args: List[str], region: str) -> Any:
    cmd = ["aws", "--region", region, "--output", "json"] + args
    code, out, err = run_cmd(cmd)
    if code != 0:
        raise RuntimeError(f"Error AWS CLI ({' '.join(args)}): {err or out}")
    return json.loads(out) if out else {}


def git_pull_with_diff(branch: str) -> Tuple[str, str, List[str]]:
    """Sincroniza con origin/<branch> y devuelve (old_sha, new_sha, changed_files)."""
    _, old_sha, _ = run_cmd(["git", "rev-parse", "HEAD"], cwd=REPO_ROOT)

    code, _, err = run_cmd(["git", "fetch", "origin", branch], cwd=REPO_ROOT)
    if code != 0:
        log("WARN", f"git fetch falló: {err}")
        return old_sha, old_sha, []

    code, out, err = run_cmd(["git", "reset", "--hard", f"origin/{branch}"], cwd=REPO_ROOT)
    if code != 0:
        log("WARN", f"git reset falló: {err}")
        return old_sha, old_sha, []

    _, new_sha, _ = run_cmd(["git", "rev-parse", "HEAD"], cwd=REPO_ROOT)
    if old_sha == new_sha or not old_sha:
        return old_sha, new_sha, []

    _, diff_out, _ = run_cmd(["git", "diff", "--name-only", old_sha, new_sha], cwd=REPO_ROOT)
    changed = [line.strip() for line in diff_out.splitlines() if line.strip()]
    log("GIT", f"Nuevo commit detectado {old_sha[:7]} -> {new_sha[:7]} ({len(changed)} archivos modificados)")
    return old_sha, new_sha, changed


def detect_affected_components(changed_files: List[str]) -> Tuple[Set[str], bool]:
    services: Set[str] = set()
    frontend_changed = False

    for f in changed_files:
        norm = f.replace("\\", "/")
        if norm.startswith("frontend/"):
            frontend_changed = True
        elif norm.startswith("backend/"):
            matched_specific = False
            for svc in ALL_SERVICES:
                if norm.startswith(f"backend/app/{svc}/"):
                    services.add(svc)
                    matched_specific = True
            if not matched_specific and (
                norm.startswith("backend/app/core/")
                or norm == "backend/app/database.py"
                or norm == "backend/requirements.txt"
            ):
                services.update(ALL_SERVICES)

    return services, frontend_changed


def get_account_id(region: str) -> str:
    data = aws_json(["sts", "get-caller-identity"], region)
    return data["Account"]


def auto_build_and_rollout(
    changed_services: Set[str],
    frontend_changed: bool,
    new_sha: str,
    state_path: Path,
) -> None:
    if not changed_services and not frontend_changed:
        return

    desired = json.loads(state_path.read_text(encoding="utf-8"))
    region = desired.get("aws_region", os.getenv("AWS_DEFAULT_REGION", "us-east-1"))
    cluster = desired["cluster"]
    account_id = get_account_id(region)
    short_sha = new_sha[:7]

    if changed_services:
        registry = f"{account_id}.dkr.ecr.{region}.amazonaws.com"
        log("BUILD", f"Reconstruyendo microservicios modificados ({', '.join(sorted(changed_services))}) -> tag {short_sha}")
        code, pwd, err = run_cmd(["aws", "ecr", "get-login-password", "--region", region])
        if code != 0:
            raise RuntimeError(f"Error login ECR: {err}")
        code, _, err = run_cmd(["docker", "login", "--username", "AWS", "--password-stdin", registry], input_text=pwd)
        if code != 0:
            raise RuntimeError(f"Docker login ECR falló: {err}")

        backend_dir = REPO_ROOT / "backend"
        for svc in sorted(changed_services):
            spec = desired["services"].get(svc)
            if not spec:
                continue
            repo_url = f"{registry}/{spec['ecr_repo']}"
            log("BUILD", f"[{svc}] docker build & push {repo_url}:{short_sha} (+ :latest)...")
            code, _, err = run_cmd(
                [
                    "docker", "build", "-f", f"app/{svc}/Dockerfile",
                    "-t", f"{repo_url}:{short_sha}",
                    "-t", f"{repo_url}:latest",
                    ".",
                ],
                cwd=backend_dir,
            )
            if code != 0:
                log("ERROR", f"[{svc}] docker build falló: {err}")
                continue
            run_cmd(["docker", "push", f"{repo_url}:{short_sha}"])
            run_cmd(["docker", "push", f"{repo_url}:latest"])

            # Si desired-state.json apunta a 'latest', forzamos rolling deployment para tomar la nueva imagen
            if spec.get("image_tag", "latest") == "latest":
                aws_json(
                    [
                        "ecs", "update-service",
                        "--cluster", cluster,
                        "--service", spec["service_name"],
                        "--force-new-deployment",
                    ],
                    region,
                )
                log("ROLLOUT", f"[{svc}] Nuevo despliegue forzado en ECS ({spec['service_name']}) con commit {short_sha}")

    if frontend_changed:
        log("BUILD", "Cambios en frontend/ detectados: compilando React SPA en contenedor node:20-alpine...")
        alb_resp = aws_json(["elbv2", "describe-load-balancers", "--names", "alb-portal-api"], region)
        alb_dns = alb_resp["LoadBalancers"][0]["DNSName"]
        alb_url = f"http://{alb_dns}"
        front_bucket = f"portal-front-{account_id}"
        front_dir = REPO_ROOT / "frontend"

        (front_dir / ".env.production").write_text(
            f"VITE_AUTH_URL={alb_url}\n"
            f"VITE_COMPANIES_URL={alb_url}\n"
            f"VITE_GRADUATES_URL={alb_url}\n"
            f"VITE_MATCHMAKING_URL={alb_url}\n"
            f"VITE_DASHBOARD_URL={alb_url}\n",
            encoding="utf-8",
        )

        code, _, err = run_cmd(
            [
                "docker", "run", "--rm",
                "-v", f"{front_dir}:/app",
                "-w", "/app",
                "node:20-alpine",
                "sh", "-c", "npm ci --no-audit --no-fund && npm run build",
            ]
        )
        if code != 0:
            log("ERROR", f"Build del frontend falló: {err}")
            return

        run_cmd(["aws", "s3", "sync", str(front_dir / "dist"), f"s3://{front_bucket}", "--delete", "--region", region])
        for route in SPA_ROUTES:
            run_cmd(
                [
                    "aws", "s3", "cp", str(front_dir / "dist" / "index.html"),
                    f"s3://{front_bucket}/{route}",
                    "--content-type", "text/html", "--region", region,
                ]
            )
        log("ROLLOUT", f"Frontend SPA actualizado en s3://{front_bucket} (commit {short_sha})")


def strip_task_def_for_register(task_def: Dict[str, Any]) -> Dict[str, Any]:
    allowed_keys = {
        "family",
        "taskRoleArn",
        "executionRoleArn",
        "networkMode",
        "containerDefinitions",
        "volumes",
        "placementConstraints",
        "requiresCompatibilities",
        "cpu",
        "memory",
        "runtimePlatform",
        "ephemeralStorage",
    }
    return {k: v for k, v in task_def.items() if k in allowed_keys and v is not None}


def reconcile_once(state_path: Path, dry_run: bool = False) -> bool:
    if not state_path.exists():
        raise FileNotFoundError(f"No existe el manifiesto declarativo: {state_path}")

    desired = json.loads(state_path.read_text(encoding="utf-8"))
    region = desired.get("aws_region", os.getenv("AWS_DEFAULT_REGION", "us-east-1"))
    cluster = desired["cluster"]
    sync_policy = desired.get("syncPolicy", {})
    self_heal = bool(sync_policy.get("selfHeal", True))
    respect_autoscale = bool(sync_policy.get("respectAutoscalingBounds", True))

    account_id = get_account_id(region)
    services_spec: Dict[str, Dict[str, Any]] = desired["services"]

    service_names = [cfg["service_name"] for cfg in services_spec.values()]
    ecs_resp = aws_json(
        ["ecs", "describe-services", "--cluster", cluster, "--services"] + service_names,
        region,
    )
    live_by_name = {
        svc["serviceName"]: svc
        for svc in ecs_resp.get("services", [])
        if svc.get("status") == "ACTIVE"
    }

    any_drift = False

    for key, spec in services_spec.items():
        svc_name = spec["service_name"]
        container_name = spec["container_name"]
        ecr_repo = spec["ecr_repo"]
        desired_tag = spec["image_tag"]
        desired_count = int(spec["desired_count"])
        min_replicas = int(spec.get("min_replicas", desired_count))
        max_replicas = int(spec.get("max_replicas", desired_count))
        desired_image = f"{account_id}.dkr.ecr.{region}.amazonaws.com/{ecr_repo}:{desired_tag}"

        live = live_by_name.get(svc_name)
        if not live:
            log("WARN", f"[{key}] Servicio '{svc_name}' no está ACTIVE en clúster '{cluster}'. Ejecuta 'terraform apply' primero.")
            any_drift = True
            continue

        live_td_arn = live["taskDefinition"]
        live_desired_count = int(live["desiredCount"])
        live_running_count = int(live["runningCount"])

        td_resp = aws_json(["ecs", "describe-task-definition", "--task-definition", live_td_arn], region)
        live_td = td_resp["taskDefinition"]

        current_image = None
        for c in live_td.get("containerDefinitions", []):
            if c.get("name") == container_name:
                current_image = c.get("image")
                break

        image_drift = current_image != desired_image

        if respect_autoscale:
            count_drift = not (min_replicas <= live_desired_count <= max_replicas)
            target_count = desired_count if count_drift else live_desired_count
        else:
            count_drift = live_desired_count != desired_count
            target_count = desired_count

        if not image_drift and not count_drift:
            log(
                "SYNCED",
                f"[{key}] {svc_name} -> image={desired_tag} | desired={live_desired_count} running={live_running_count}",
            )
            continue

        any_drift = True
        reasons = []
        if image_drift:
            reasons.append(f"imagen actual='{current_image}' != deseada='{desired_image}'")
        if count_drift:
            reasons.append(
                f"réplicas actuales={live_desired_count} fuera de política Git (deseadas={desired_count}, rango=[{min_replicas},{max_replicas}])"
            )
        log("OUT_OF_SYNC", f"[{key}] Deriva detectada en {svc_name}: {'; '.join(reasons)}")

        if dry_run or not self_heal:
            log("DRY_RUN", f"[{key}] Sin aplicar cambios (dry_run={dry_run}, selfHeal={self_heal}).")
            continue

        new_td_arn = live_td_arn
        if image_drift:
            new_td_payload = strip_task_def_for_register(live_td)
            for c in new_td_payload["containerDefinitions"]:
                if c.get("name") == container_name:
                    c["image"] = desired_image

            with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as tmp:
                json.dump(new_td_payload, tmp)
                tmp_path = tmp.name

            try:
                reg = aws_json(
                    ["ecs", "register-task-definition", "--cli-input-json", f"file://{tmp_path}"],
                    region,
                )
                new_td_arn = reg["taskDefinition"]["taskDefinitionArn"]
                log("RECONCILE", f"[{key}] Nueva revisión registrada: {new_td_arn}")
            finally:
                Path(tmp_path).unlink(missing_ok=True)

        update_args = [
            "ecs",
            "update-service",
            "--cluster",
            cluster,
            "--service",
            svc_name,
            "--task-definition",
            new_td_arn,
            "--desired-count",
            str(target_count),
            "--force-new-deployment",
        ]
        aws_json(update_args, region)
        log(
            "HEALED",
            f"[{key}] {svc_name} reconciliado -> image={desired_tag}, desiredCount={target_count}",
        )

    return not any_drift


def main() -> int:
    parser = argparse.ArgumentParser(description="Agente GitOps + Auto-Build Pull para Amazon ECS Fargate")
    parser.add_argument("--env", default="prod", help="Entorno en gitops/environments/<env>/desired-state.json")
    parser.add_argument("--branch", default="main", help="Rama de Git para --git-pull")
    parser.add_argument("--git-pull", action="store_true", help="Ejecuta git fetch + reset antes de reconciliar (modelo pull)")
    parser.add_argument("--auto-build", action="store_true", help="Recompila y despliega automáticamente backend/frontend al detectar commits nuevos en GitHub")
    parser.add_argument("--dry-run", action="store_true", help="Solo detecta deriva sin aplicar cambios")
    parser.add_argument("--watch", type=int, default=0, help="Intervalo en segundos para reconciliación continua (0 = una sola ejecución)")
    args = parser.parse_args()

    state_path = REPO_ROOT / "gitops" / "environments" / args.env / "desired-state.json"

    while True:
        try:
            if args.git_pull:
                old_sha, new_sha, changed_files = git_pull_with_diff(args.branch)
                if args.auto_build and changed_files and not args.dry_run:
                    svcs, front = detect_affected_components(changed_files)
                    auto_build_and_rollout(svcs, front, new_sha, state_path)
            in_sync = reconcile_once(state_path, dry_run=args.dry_run)
            if args.watch <= 0:
                return 0 if (in_sync or not args.dry_run) else 2
        except Exception as exc:
            log("ERROR", str(exc))
            if args.watch <= 0:
                return 1
        time.sleep(args.watch)


if __name__ == "__main__":
    sys.exit(main())
