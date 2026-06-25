# ECS Fargate CI/CD — GitHub Actions

Manual deployment workflows for Amazon ECS Fargate across **dev**, **staging**,
and **production** environments. Each environment is a separate GitHub Actions
workflow triggered manually from the GitHub UI — no automatic deploys, full
human control.

---

## How It Works

```
GitHub Actions UI
  └── Actions tab → pick workflow → Run workflow → type "deploy" → click Run
        └── GitHub runner (ubuntu-latest)
              └── scripts/deploy.sh
                    ├── ECR login
                    ├── docker build + push (SHA-tagged image)
                    ├── Register new ECS task definition revision
                    ├── aws ecs update-service
                    └── aws ecs wait services-stable
                          ├── ✅ success → done
                          └── ❌ fail   → auto-rollback to previous revision
```

---

## Repo Structure

```
cicd-pipelines/
└── ecs-pipelines/
    ├── .github/
    │   └── workflows/
    │       ├── deploy-dev.yml        # Manual deploy to dev
    │       ├── deploy-staging.yml    # Manual deploy to staging
    │       └── deploy-prod.yml       # Manual deploy to prod (+ reason field)
    ├── scripts/
    │   └── deploy.sh                 # Core deployment logic
    ├── .env.example                  # All variable names with example values
    ├── .gitignore
    └── README.md
```

---

## Step 1 — Create the GitHub Repo

```bash
git clone https://github.com/HabibQayoom/cicd-pipelines.git
cd cicd-pipelines/ecs-pipelines
# or start fresh:
git init && git add . && git commit -m "Initial ECS CI/CD setup"
git remote add origin https://github.com/HabibQayoom/cicd-pipelines.git
git push -u origin main
```

---

## Step 2 — Add Secrets and Variables in GitHub

Go to your repo → **Settings → Secrets and variables → Actions**

### Secrets (sensitive — use the Secrets tab)

These are encrypted and never shown in logs.

| Secret name | What to put |
|---|---|
| `DEV_AWS_ACCESS_KEY_ID` | IAM access key for dev |
| `DEV_AWS_SECRET_ACCESS_KEY` | IAM secret key for dev |
| `DEV_AWS_ACCOUNT_ID` | 12-digit AWS account ID for dev |
| `STAGING_AWS_ACCESS_KEY_ID` | IAM access key for staging |
| `STAGING_AWS_SECRET_ACCESS_KEY` | IAM secret key for staging |
| `STAGING_AWS_ACCOUNT_ID` | 12-digit AWS account ID for staging |
| `PROD_AWS_ACCESS_KEY_ID` | IAM access key for prod |
| `PROD_AWS_SECRET_ACCESS_KEY` | IAM secret key for prod |
| `PROD_AWS_ACCOUNT_ID` | 12-digit AWS account ID for prod |

### Variables (non-sensitive — use the Variables tab)

| Variable name | Example value |
|---|---|
| `DEV_AWS_REGION` | `us-east-1` |
| `DEV_ECR_REPO_NAME` | `my-app-dev` |
| `DEV_CLUSTER_NAME` | `my-cluster-dev` |
| `DEV_SERVICE_NAME` | `my-app-dev` |
| `DEV_TASK_FAMILY` | `my-app-dev` |
| `DEV_CONTAINER_NAME` | `my-app` |
| `DEV_SECRET_MANAGER_NAME` | `my-app/dev/secrets` *(optional)* |
| `STAGING_AWS_REGION` | `us-east-1` |
| `STAGING_ECR_REPO_NAME` | `my-app-staging` |
| `STAGING_CLUSTER_NAME` | `my-cluster-staging` |
| `STAGING_SERVICE_NAME` | `my-app-staging` |
| `STAGING_TASK_FAMILY` | `my-app-staging` |
| `STAGING_CONTAINER_NAME` | `my-app` |
| `STAGING_SECRET_MANAGER_NAME` | `my-app/staging/secrets` *(optional)* |
| `PROD_AWS_REGION` | `us-east-1` |
| `PROD_ECR_REPO_NAME` | `my-app-prod` |
| `PROD_CLUSTER_NAME` | `my-cluster-prod` |
| `PROD_SERVICE_NAME` | `my-app-prod` |
| `PROD_TASK_FAMILY` | `my-app-prod` |
| `PROD_CONTAINER_NAME` | `my-app` |
| `PROD_SECRET_MANAGER_NAME` | `my-app/prod/secrets` *(optional)* |

---

## Step 3 — (Optional) Set Up GitHub Environments

GitHub Environments let you add **required reviewers** before a deploy runs —
useful for prod so a second person must approve before anything touches production.

1. Go to repo → **Settings → Environments**
2. Click **New environment** → name it `dev`, `staging`, or `production`
3. For `production`: click **Required reviewers** → add yourself or your team
4. Save

The workflows already reference these environment names. If you skip this step
the workflows still work — the reviewer gate is just not enforced.

---

## Step 4 — How to Trigger a Deploy

1. Go to your repo on GitHub
2. Click the **Actions** tab
3. In the left sidebar, pick the workflow:
   - `🚀 Deploy — Dev`
   - `🚀 Deploy — Staging`
   - `🚀 Deploy — Production`
4. Click **Run workflow** (top right of the workflow list)
5. In the dropdown:
   - Type `deploy` in the confirm field
   - *(Production only)* Fill in the reason field (e.g. "release v1.4.2")
6. Click the green **Run workflow** button
7. Click the running job to watch logs in real time

---

## What Happens During a Deploy

```
Step 1 — Checkout code
Step 2 — Set up Docker Buildx
Step 3 — scripts/deploy.sh runs:
    • Validates all environment variables are set
    • Builds image tag: <git-sha>-<timestamp>  e.g. a1b2c3d-20250622153045
    • Logs into ECR
    • Fetches secrets from Secrets Manager → .env (if configured)
    • docker build -t <full-ecr-image> .
    • Deletes .env immediately (secrets never sit on disk)
    • docker push
    • Fetches current ECS task definition
    • Injects new image into task definition
    • Registers new task definition revision
    • aws ecs update-service with new revision
    • aws ecs wait services-stable  (~5-10 min)
    • ✅ If stable: logs success summary
    • ❌ If not stable: rolls back to previous revision, exits 1
Step 4 — Posts deployment summary to GitHub Actions job summary
```

---

## Image Tagging

Every deploy creates a unique image tag: `<git-sha>-<timestamp>`

```
a1b2c3d-20250622153045
│         │
│         └── date +%Y%m%d%H%M%S
└── git rev-parse --short HEAD (7 chars)
```

Benefits:
- Trace any running container back to its exact Git commit
- Re-deploying the same commit at different times never collides
- Old images stay in ECR — manual rollback is always possible

---

## Manual Rollback

If you need to roll back without running a new deploy:

```bash
# List last 5 task definition revisions
aws ecs list-task-definitions \
  --family-prefix my-app-prod \
  --sort DESC \
  --query 'taskDefinitionArns[:5]' \
  --output table

# Roll back to a specific revision
aws ecs update-service \
  --cluster  my-cluster-prod \
  --service  my-app-prod \
  --task-definition my-app-prod:42   # <-- put the revision number here
```

---

## IAM Policy for the Deployment User

Create an IAM user per environment and attach this policy:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "ecr:GetAuthorizationToken",
        "ecr:BatchCheckLayerAvailability",
        "ecr:InitiateLayerUpload",
        "ecr:UploadLayerPart",
        "ecr:CompleteLayerUpload",
        "ecr:PutImage",
        "ecr:GetDownloadUrlForLayer",
        "ecr:BatchGetImage"
      ],
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "ecs:DescribeTaskDefinition",
        "ecs:RegisterTaskDefinition",
        "ecs:UpdateService",
        "ecs:DescribeServices"
      ],
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": "iam:PassRole",
      "Resource": [
        "arn:aws:iam::YOUR_ACCOUNT_ID:role/ecsTaskExecutionRole",
        "arn:aws:iam::YOUR_ACCOUNT_ID:role/ecsTaskRole"
      ]
    },
    {
      "Effect": "Allow",
      "Action": "secretsmanager:GetSecretValue",
      "Resource": "arn:aws:secretsmanager:*:YOUR_ACCOUNT_ID:secret:*"
    }
  ]
}
```

Replace `YOUR_ACCOUNT_ID` with your real AWS account ID.

---

## Troubleshooting

**Workflow doesn't appear in Actions tab**
→ Make sure the `.github/workflows/` directory is committed and pushed.
GitHub only shows workflows that exist on the **default branch**.

**`if: confirm == 'deploy'` check fails / workflow skips immediately**
→ You typed something other than exactly `deploy` in the confirm field.
It is case-sensitive.

**`No basic auth credentials` / ECR login fails**
→ `ecr:GetAuthorizationToken` is missing from the IAM policy.

**Service never stabilises / auto-rollback fires**
→ The new container is crashing on startup. Go to ECS console → cluster →
service → Tasks tab → click the stopped task → Logs. Fix the app, redeploy.

**`AccessDenied` on `register-task-definition`**
→ Add `ecs:RegisterTaskDefinition` to the IAM policy.

**`AccessDenied` on `iam:PassRole`**
→ The IAM user needs `iam:PassRole` on the task execution role ARN.
Check the exact role ARN in your ECS task definition.

**Production workflow asks for reviewer approval and nobody gets notified**
→ Go to Settings → Environments → production → Required reviewers →
make sure real GitHub usernames are added, not just the environment name.
