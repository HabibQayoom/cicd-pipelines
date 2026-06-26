# Vercel CI/CD Pipeline — GitHub Actions

Automated deployment pipeline for a Next.js / TypeScript application to Vercel,
with separate staging and production environments, branch protection, and
role-restricted production deployments.

---

## How It Works

```
Push to any branch / open PR
        │
        ▼
   ┌──────────┐
   │  checks  │  always runs
   │          │  • npm install
   │          │  • TypeScript check (tsc --noEmit)
   └────┬─────┘  • npm run build
        │
        │  only if checks pass
        │
   ┌────┴──────────────────────────────────┐
   │                                       │
   ▼                                       ▼
┌──────────────────────────┐   ┌────────────────────────────┐
│      deploy-staging      │   │     deploy-production      │
│                          │   │                            │
│  Runs when:              │   │  Runs when:                │
│  • Push to main (auto)   │   │  • Manual trigger only     │
│  • Manual trigger        │   │  • environment = production│
│    + environment=staging │   │  • any actor    │
│      │   │                            │
│                          │   │  Deploys to:               │
│  Deploys to:             │   │  Vercel project: aio-prod  │
│  Vercel project: aio-stag│   └────────────────────────────┘
└──────────────────────────┘
```

---

## Workflow File

`.github/workflows/vercel.yml`

### Triggers

| Event | What happens |
|---|---|
| Push to `main` | `checks` runs → `deploy-staging` runs automatically |
| Pull request to `main` | `checks` runs only — no deploy |
| Manual dispatch (staging) | `checks` runs → `deploy-staging` runs (any authorized user) |
| Manual dispatch (production) | `checks` runs → `deploy-production` runs (any authorized user) |

### Jobs

**`checks`** — runs on every trigger:
- Checks out code at the exact SHA or branch specified
- Sets up Node.js 20.9.0 with npm cache
- Runs `npm install`
- Runs TypeScript check (`tsc --noEmit --skipLibCheck`)
- Builds the project (`npm run build`)
- If this fails, no deploy happens

**`deploy-staging`** — runs after `checks` passes:
- Deploys to the Vercel staging project (`aio-stag`) using `VERCEL_PROJECT_ID_STAG`
- Uses `--prod` flag so the deployment is promoted (not a preview URL)
- Automatic on every push to `main`, or manual by `YOUR_GITHUB_USERNAME`

**`deploy-production`** — runs after `checks` passes:
- Deploys to the Vercel production project (`aio-prod`) using `VERCEL_PROJECT_ID_PROD`
- **Manual only** — never runs automatically
- Restricted to actor `YOUR_GITHUB_USERNAME` only — anyone else triggering will be skipped

---

## Step 1 — Add GitHub Secrets

Go to: **GitHub repo → Settings → Secrets and variables → Actions → Secrets tab**

| Secret | Where to get it |
|---|---|
| `VERCEL_TOKEN` | vercel.com → Account Settings → Tokens → Create |
| `VERCEL_ORG_ID` | vercel.com → Team Settings → General → Team ID |
| `VERCEL_PROJECT_ID_STAG` | vercel.com → aio-stag project → Settings → General → Project ID |
| `VERCEL_PROJECT_ID_PROD` | vercel.com → aio-prod project → Settings → General → Project ID |

> **Never commit these values.** They are encrypted by GitHub and only
> injected at runtime.

---

## Step 2 — Set Up GitHub Environments

Go to: **GitHub repo → Settings → Environments**

Create two environments:

**`staging`**
- No required reviewers needed (auto-deploys on push to main)
- Optional: add deployment branch rules

**`production`**
- Click **Required reviewers** → add `YOUR_GITHUB_USERNAME`
- This means even if the `if:` condition passes, GitHub will pause
  and wait for manual approval before the job runs
- Optional: restrict to `main` branch only

---

## Step 3 — Set Up Branch Protection

The file `docs/branch-protection.yml` documents the branch protection rules.
GitHub does not read this file automatically — you set these manually.

Go to: **GitHub repo → Settings → Branches → Add branch ruleset**

### For `main` branch:

| Setting | Value |
|---|---|
| Required status checks | `checks` must pass |
| Require PR before merging | ✅ enabled |
| Required approving reviews | 1 |
| Dismiss stale reviews | ✅ enabled |
| Require code owner review | ✅ enabled |
| Restrict who can push | `YOUR_GITHUB_USERNAME` only |
| Allow force pushes | ❌ disabled |
| Allow deletions | ❌ disabled |

### For `aios-staging` branch:

Same settings as `main`.

> These rules mean: **nobody can push directly to main** — all changes must
> go through a PR, pass the `checks` job, and get approved by `YOUR_GITHUB_USERNAME`.

---

## How to Deploy

### Automatic staging deploy
Just push or merge to `main`:
```bash
git checkout main
git merge my-feature-branch
git push origin main
# → checks runs → deploy-staging runs automatically
```

### Manual staging deploy
1. GitHub repo → **Actions** tab
2. Click **CI/CD Pipeline**
3. Click **Run workflow**
4. Select `environment: staging`
5. Optionally paste a specific commit SHA in the `ref` field
6. Click **Run workflow**

### Manual production deploy
Same steps as above but:
- Select `environment: production`
- You **must** be logged in as `YOUR_GITHUB_USERNAME` — any other account will be skipped
- If you set up the GitHub Environment with required reviewers, you'll
  also get an approval prompt before the job runs

---

## The `ref` Input Field

When triggering manually you can optionally put a specific commit SHA or
branch name in the `ref` field:

```
Leave empty  →  deploys whatever is on the current HEAD of the branch
a1b2c3d      →  deploys that exact commit (useful for rolling back)
main         →  deploys latest main
```

This is useful for hotfixes or rollbacks — deploy a specific known-good commit
to production without changing what's on main.

---

## Why Two Separate Vercel Projects?

Staging and production are **completely separate Vercel projects** (`aio-stag`
and `aio-prod`). This means:

- Different environment variables per environment (set in Vercel dashboard)
- Different custom domains
- Different deployment history
- A broken staging deploy can never affect production
- Both use `--prod` so they get a stable URL (not a preview hash URL)

---

## Repo Structure

```
cicd-pipelines/
└── vercel-pipelines/
    ├── .github/
    │   └── workflows/
    │       └── vercel.yml          # The main CI/CD workflow
    ├── docs/
    │   └── branch-protection.yml  # Branch protection reference (manual setup)
    ├── .env.example                # Secret names and where to get values
    ├── .gitignore
    └── README.md
```

---

## Troubleshooting

**`deploy-production` job is skipped even when I trigger it manually**
→ The `if:` condition checks `github.actor == 'YOUR_GITHUB_USERNAME'` — you must be
logged into GitHub as that exact account. Check spelling/capitalisation.

**TypeScript check fails but code works locally**
→ Your local `tsconfig.json` might be different from what the pipeline uses.
Run `npx tsc --noEmit --skipLibCheck` locally to reproduce.

**Vercel deploy fails with `not authorized`**
→ `VERCEL_TOKEN` is wrong or expired. Generate a new one at
vercel.com → Account Settings → Tokens.

**Wrong project gets deployed**
→ Double-check `VERCEL_PROJECT_ID_STAG` and `VERCEL_PROJECT_ID_PROD` — they
are easy to swap. Verify in Vercel dashboard → project → Settings → Project ID.

**Build passes locally but fails in CI**
→ Likely a missing env variable the build needs. Add it to the GitHub
Actions environment variables (non-secret vars go in Variables tab,
secrets go in Secrets tab).

**PR checks not being enforced**
→ Branch protection is not set up yet. Follow Step 3 above.
