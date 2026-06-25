#!/bin/bash
# =============================================================================
# ECS Fargate Deployment Script
# Called by GitHub Actions workflows — not meant to be run directly.
# Builds a Docker image, pushes to ECR, updates the ECS task definition,
# and rolls out with stability gating + automatic rollback on failure.
# =============================================================================
set -euo pipefail

# ── Install dependencies if missing ──────────────────────────────────────────
if ! command -v aws &>/dev/null; then
  echo "::group::Installing AWS CLI"
  apt-get update -qq && apt-get install -y -qq unzip curl jq
  curl -sSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
  unzip -q awscliv2.zip && ./aws/install --update
  rm -rf awscliv2.zip aws/
  echo "::endgroup::"
fi
if ! command -v jq &>/dev/null; then
  apt-get update -qq && apt-get install -y -qq jq
fi

aws --version

# ── Validate required environment variables ───────────────────────────────────
required_vars=(
  AWS_REGION
  AWS_ACCOUNT_ID
  ECR_REPO_NAME
  CLUSTER_NAME
  SERVICE_NAME
  TASK_FAMILY
  CONTAINER_NAME
  AWS_ACCESS_KEY_ID
  AWS_SECRET_ACCESS_KEY
)

missing=()
for var in "${required_vars[@]}"; do
  [[ -z "${!var:-}" ]] && missing+=("$var")
done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "::error::Missing required environment variables:"
  printf '  - %s\n' "${missing[@]}"
  exit 1
fi

# ── Build image tag ───────────────────────────────────────────────────────────
VERSION=$(date +%Y%m%d%H%M%S)
SHORT_SHA=$(git rev-parse --short HEAD)
IMAGE_TAG="${SHORT_SHA}-${VERSION}"
FULL_IMAGE="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPO_NAME}:${IMAGE_TAG}"

echo "::notice::Image tag: ${IMAGE_TAG}"
echo "image_tag=${IMAGE_TAG}"     >> "${GITHUB_OUTPUT:-/dev/null}"
echo "full_image=${FULL_IMAGE}"   >> "${GITHUB_OUTPUT:-/dev/null}"

# ── Configure AWS credentials ─────────────────────────────────────────────────
aws configure set aws_access_key_id     "$AWS_ACCESS_KEY_ID"
aws configure set aws_secret_access_key "$AWS_SECRET_ACCESS_KEY"
aws configure set default.region        "$AWS_REGION"

# ── ECR login ─────────────────────────────────────────────────────────────────
echo "::group::ECR Login"
aws ecr get-login-password --region "$AWS_REGION" \
  | docker login --username AWS --password-stdin \
      "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
echo "::endgroup::"

# ── Secrets Manager (optional) ────────────────────────────────────────────────
if [[ -n "${SECRET_MANAGER_NAME:-}" ]]; then
  echo "::group::Fetching secrets: ${SECRET_MANAGER_NAME}"
  aws secretsmanager get-secret-value \
    --secret-id "$SECRET_MANAGER_NAME" \
    --query SecretString \
    --output text \
    | jq -r 'to_entries | .[] | "\(.key)=\(.value)"' > .env
  echo "Secrets written to .env"
  echo "::endgroup::"
else
  touch .env
fi

# ── Docker build & push ───────────────────────────────────────────────────────
echo "::group::Docker Build & Push"
docker build -t "$FULL_IMAGE" .
rm -f .env   # delete secrets immediately after build
docker push "$FULL_IMAGE"
echo "::endgroup::"

# ── Update ECS task definition ────────────────────────────────────────────────
echo "::group::Update Task Definition"
TASK_DEF_JSON=$(aws ecs describe-task-definition --task-definition "$TASK_FAMILY")

NEW_TASK_DEF=$(echo "$TASK_DEF_JSON" \
  | jq \
      --arg IMAGE     "$FULL_IMAGE" \
      --arg CONTAINER "$CONTAINER_NAME" \
      '.taskDefinition
       | {family, executionRoleArn, taskRoleArn, networkMode,
          containerDefinitions, volumes, placementConstraints,
          requiresCompatibilities, cpu, memory}
       | .containerDefinitions |= map(
           if .name == $CONTAINER then .image = $IMAGE else . end
         )')

NEW_TASK_DEF_ARN=$(aws ecs register-task-definition \
  --cli-input-json "$NEW_TASK_DEF" \
  | jq -r '.taskDefinition.taskDefinitionArn')

echo "New task definition: ${NEW_TASK_DEF_ARN}"
echo "task_def_arn=${NEW_TASK_DEF_ARN}" >> "${GITHUB_OUTPUT:-/dev/null}"
echo "::endgroup::"

# ── Roll out ──────────────────────────────────────────────────────────────────
echo "::group::ECS Service Update"
aws ecs update-service \
  --cluster "$CLUSTER_NAME" \
  --service "$SERVICE_NAME" \
  --task-definition "$NEW_TASK_DEF_ARN" \
  --output json \
  | jq -r '.service | "Service: \(.serviceName) | Desired: \(.desiredCount) | Running: \(.runningCount)"'
echo "::endgroup::"

echo "Waiting for service to stabilise..."
if aws ecs wait services-stable \
     --cluster  "$CLUSTER_NAME" \
     --services "$SERVICE_NAME"; then
  echo "::notice::✅ Deployment successful — ${FULL_IMAGE}"
else
  echo "::error::Deployment failed — rolling back..."
  PREV_ARN=$(aws ecs describe-services \
    --cluster "$CLUSTER_NAME" \
    --services "$SERVICE_NAME" \
    | jq -r '.services[0].deployments[]
              | select(.status=="PRIMARY") | .taskDefinition' \
    | head -1)
  if [[ -n "$PREV_ARN" ]]; then
    aws ecs update-service \
      --cluster "$CLUSTER_NAME" \
      --service "$SERVICE_NAME" \
      --task-definition "$PREV_ARN" > /dev/null
    echo "::warning::Rolled back to: ${PREV_ARN}"
  fi
  exit 1
fi
