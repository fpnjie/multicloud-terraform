# How-To: Deploy an Ubuntu + Apache2 Web Server to AWS, Azure, and GCP with Terraform

A complete, step-by-step walkthrough of this project — from a blank machine to three running web servers, one on each major cloud, all managed from a single Terraform configuration and published to GitHub.

---

## Table of Contents

1. [What This Project Builds](#1-what-this-project-builds)
2. [How the Code Is Organized](#2-how-the-code-is-organized)
3. [Prerequisites](#3-prerequisites)
4. [Step 1 — Install Terraform](#4-step-1--install-terraform)
5. [Step 2 — Set Up Cloud Credentials](#5-step-2--set-up-cloud-credentials)
6. [Step 3 — Create an SSH Key](#6-step-3--create-an-ssh-key)
7. [Step 4 — Configure the Project](#7-step-4--configure-the-project)
8. [Step 5 — Initialize Terraform](#8-step-5--initialize-terraform)
9. [Step 6 — Plan and Review](#9-step-6--plan-and-review)
10. [Step 7 — Deploy](#10-step-7--deploy)
11. [Step 8 — Verify the Servers](#11-step-8--verify-the-servers)
12. [Step 9 — Push the Project to GitHub](#12-step-9--push-the-project-to-github)
13. [Step 10 — CI with GitHub Actions](#13-step-10--ci-with-github-actions)
14. [Step 11 — Tear Everything Down](#14-step-11--tear-everything-down)
15. [Understanding the Resources, Cloud by Cloud](#15-understanding-the-resources-cloud-by-cloud)
16. [Troubleshooting](#16-troubleshooting)
17. [Cost Notes](#17-cost-notes)
18. [Security Checklist](#18-security-checklist)
19. [Next Steps and Improvements](#19-next-steps-and-improvements)

---

## 1. What This Project Builds

The same nine-step web-server stack is created on **AWS**, **Azure**, and **GCP**:

1. A VPC (virtual network) — an isolated private network in the cloud
2. An Internet Gateway — the door between that network and the internet
3. A custom route table — sends `0.0.0.0/0` (all traffic) out through the gateway
4. A subnet — a slice of the VPC's IP space where the server lives
5. A route-table association — attaches the route table to the subnet
6. A security group / firewall — allows inbound TCP on ports **22 (SSH), 80 (HTTP), 443 (HTTPS)**
7. A network interface with a **fixed private IP** inside the subnet
8. An **Elastic / static public IP** attached to that interface, so the address survives reboots
9. An **Ubuntu 22.04** virtual machine that installs and enables **Apache2** automatically at first boot

When `terraform apply` completes, you get three public IP addresses. Opening any of them in a browser shows an Apache welcome page served from that cloud.

The private IPs are deliberately distinct so nothing overlaps if you ever peer the networks:

| Cloud | VPC CIDR | Subnet CIDR | Server private IP |
|---|---|---|---|
| AWS | 10.0.0.0/16 | 10.0.1.0/24 | 10.0.1.50 |
| Azure | 10.1.0.0/16 | 10.1.1.0/24 | 10.1.1.50 |
| GCP | 10.2.0.0/16 (logical) | 10.2.1.0/24 | 10.2.1.50 |

---

## 2. How the Code Is Organized

```
multicloud-terraform/
├── main.tf                      # Terraform version, required providers, provider config
├── aws.tf                       # All AWS resources (steps 1–9)
├── azure.tf                     # All Azure resources (steps 1–9)
├── gcp.tf                       # All GCP resources (steps 1–9)
├── variables.tf                 # Every input variable, with descriptions and defaults
├── outputs.tf                   # Public IPs and ready-made SSH commands
├── terraform.tfvars.example     # Template for your values (copy → terraform.tfvars)
├── scripts/
│   └── install_apache.sh        # One startup script shared by all three clouds
├── .gitignore                   # Keeps state files, tfvars, and keys out of git
├── .github/
│   └── workflows/
│       └── terraform.yml        # CI: terraform fmt + validate on every push/PR
└── README.md                    # Project overview
```

Terraform reads **every `.tf` file in the directory** and merges them into one configuration — the split into `aws.tf` / `azure.tf` / `gcp.tf` is purely for human readability. You could concatenate them into a single `main.tf` and Terraform would behave identically.

Key design choices worth knowing:

- **One shared startup script.** `scripts/install_apache.sh` is referenced by all three VMs via `file("${path.module}/scripts/install_apache.sh")`. AWS passes it as `user_data`, Azure as base64-encoded `custom_data`, GCP as `metadata_startup_script`. Change Apache config in one place and all three clouds pick it up.
- **`allowed_cidr` variable.** All firewall rules read from a single variable so you can lock ports 22/80/443 down to your own IP in one line.
- **Version pins.** `main.tf` pins provider major versions (`aws ~> 5.0`, `azurerm ~> 3.100`, `google ~> 5.0`) so a provider upgrade can't silently break the config.

---

## 3. Prerequisites

You need, in total:

- A machine with a terminal (Linux, macOS, or Windows with WSL/PowerShell)
- **Terraform >= 1.5** (installed in Step 1)
- An **AWS account** with an IAM user or role that can create EC2/VPC resources, plus an **existing EC2 key pair** in your chosen region
- An **Azure subscription** and the **Azure CLI** (`az`)
- A **GCP project** with billing enabled, the **Compute Engine API** turned on, and the **gcloud CLI**
- An **SSH key pair** on your machine (created in Step 3 if you don't have one)
- **Git** and a **GitHub account** (for Steps 9–10)

You do *not* have to deploy to all three clouds — see [Deploying only one cloud](#deploying-only-one-cloud) in Step 7.

---

## 4. Step 1 — Install Terraform

**macOS (Homebrew):**

```bash
brew tap hashicorp/tap
brew install hashicorp/tap/terraform
```

**Ubuntu / Debian:**

```bash
wget -O- https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt update && sudo apt install terraform
```

**Windows:** install via `winget install HashiCorp.Terraform` or download the binary from the HashiCorp downloads page and add it to your PATH.

Verify:

```bash
terraform -version
# Terraform v1.9.x (anything >= 1.5 works)
```

---

## 5. Step 2 — Set Up Cloud Credentials

Terraform authenticates to each cloud the same way that cloud's own CLI does. Configure whichever clouds you plan to deploy to.

### 5.1 AWS

Install the AWS CLI, then:

```bash
aws configure
# AWS Access Key ID:     <from IAM → Users → Security credentials>
# AWS Secret Access Key: <shown once at key creation>
# Default region name:   us-east-1
# Default output format: json
```

Verify:

```bash
aws sts get-caller-identity
```

You also need an **EC2 key pair** in the region you'll deploy to. If you don't have one:

```bash
aws ec2 create-key-pair --key-name my-terraform-key \
  --query 'KeyMaterial' --output text > my-terraform-key.pem
chmod 400 my-terraform-key.pem
```

Keep the `.pem` file safe — it's the private key for SSH-ing into the AWS server, and AWS never shows it again. Note the key *name* (`my-terraform-key`); you'll put it in `terraform.tfvars`.

### 5.2 Azure

Install the Azure CLI, then:

```bash
az login
```

A browser window opens; sign in. Then find your subscription ID:

```bash
az account show --query id -o tsv
```

Copy that GUID — it goes into `terraform.tfvars` as `azure_subscription_id`.

### 5.3 GCP

Install the gcloud CLI, then:

```bash
gcloud auth application-default login
gcloud config set project YOUR_PROJECT_ID
```

Enable the Compute Engine API (one-time per project):

```bash
gcloud services enable compute.googleapis.com
```

Your project ID (not the project *name* — the ID, e.g. `my-project-123456`) goes into `terraform.tfvars` as `gcp_project_id`.

> **Note on the full apply:** because all three providers are declared in one configuration, `terraform plan`/`apply` without targets needs valid credentials for **all three** clouds. If you only want one cloud, use `-target` (Step 7) or delete the other clouds' `.tf` files and their provider/variable blocks.

---

## 6. Step 3 — Create an SSH Key

The Azure and GCP VMs receive your SSH *public* key at creation time (AWS uses the EC2 key pair instead). If you don't already have one at `~/.ssh/id_rsa.pub`:

```bash
ssh-keygen -t rsa -b 4096 -C "you@example.com"
# press Enter to accept the default path, optionally set a passphrase
```

Confirm the public key exists:

```bash
cat ~/.ssh/id_rsa.pub
```

If your key lives somewhere else (or you use ed25519 — note Azure's `azurerm_linux_virtual_machine` requires an RSA key for `admin_ssh_key`), set `ssh_public_key_path` accordingly in `terraform.tfvars`.

---

## 7. Step 4 — Configure the Project

Clone or unzip the project, then create your variables file from the template:

```bash
cd multicloud-terraform
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:

```hcl
# Shared
allowed_cidr        = "0.0.0.0/0"        # ← change to "YOUR_IP/32" for real use
ssh_public_key_path = "~/.ssh/id_rsa.pub"

# AWS
aws_region        = "us-east-1"
aws_key_name      = "my-terraform-key"    # ← the EC2 key pair NAME from Step 2
aws_instance_type = "t3.micro"

# Azure
azure_subscription_id = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"  # ← from az account show
azure_location        = "East US"
azure_vm_size         = "Standard_B1s"
azure_admin_username  = "azureuser"

# GCP
gcp_project_id   = "my-project-123456"    # ← project ID, not name
gcp_region       = "us-central1"
gcp_zone         = "us-central1-a"
gcp_machine_type = "e2-micro"
```

To find your public IP for `allowed_cidr`:

```bash
curl -s ifconfig.me
# e.g. 203.0.113.7  →  allowed_cidr = "203.0.113.7/32"
```

`terraform.tfvars` is listed in `.gitignore` and will never be committed. That's intentional — it contains your subscription ID and reflects your environment.

### Deploying only one cloud

You can apply a subset with resource targeting. Terraform pulls in dependencies automatically:

```bash
terraform apply -target=aws_instance.web -target=aws_eip.web        # AWS only
terraform apply -target=azurerm_linux_virtual_machine.web           # Azure only
terraform apply -target=google_compute_instance.web                 # GCP only
```

Even with `-target`, Terraform initializes all three providers, so the other clouds' credentials must at least be *present* (they won't create anything). For a permanently single-cloud setup, delete the other clouds' `.tf` files, their provider blocks in `main.tf`, and their variables/outputs.

---

## 8. Step 5 — Initialize Terraform

From the project directory:

```bash
terraform init
```

This downloads the three provider plugins (AWS, AzureRM, Google) into `.terraform/` and writes a `.terraform.lock.hcl` dependency lock file. Expected output ends with:

```
Terraform has been successfully initialized!
```

Then check formatting and validity — the same checks CI runs:

```bash
terraform fmt -recursive     # auto-formats all .tf files
terraform validate           # checks syntax and internal consistency
```

---

## 9. Step 6 — Plan and Review

```bash
terraform plan
```

Terraform contacts each cloud, compares desired state (your `.tf` files) against reality (nothing yet), and prints an execution plan. Read it — this is the whole point of Terraform. You should see roughly:

- **AWS:** ~9 resources (VPC, IGW, route table, subnet, association, security group, NIC, EIP, instance)
- **Azure:** ~10 resources (resource group, VNet, route table, subnet, association, NSG, public IP, NIC, NSG association, VM)
- **GCP:** ~5 resources (network, route, subnetwork, firewall, address, instance)

The summary line will read something like `Plan: 24 to add, 0 to change, 0 to destroy.` If the plan shows errors, fix them now — nothing has been created yet. Optionally save the plan and apply exactly what was reviewed:

```bash
terraform plan -out=tfplan
terraform apply tfplan
```

---

## 10. Step 7 — Deploy

```bash
terraform apply
```

Terraform re-plans, then asks:

```
Do you want to perform these actions?
  Enter a value: yes
```

Type `yes`. Provisioning takes roughly 2–5 minutes (the Azure VM is usually the slowest). On success you'll see the outputs:

```
Outputs:

aws_public_ip     = "3.91.xxx.xxx"
aws_ssh_command   = "ssh -i <your-key.pem> ubuntu@3.91.xxx.xxx"
azure_public_ip   = "20.42.xxx.xxx"
azure_ssh_command = "ssh azureuser@20.42.xxx.xxx"
gcp_public_ip     = "34.66.xxx.xxx"
gcp_ssh_command   = "ssh ubuntu@34.66.xxx.xxx"
```

You can reprint these anytime with `terraform output`.

Terraform also writes `terraform.tfstate` — its record of everything it created. **This file is the source of truth; never delete or hand-edit it, and never commit it** (it can contain sensitive values; the `.gitignore` already excludes it).

---

## 11. Step 8 — Verify the Servers

### In a browser

Open each public IP:

```
http://3.91.xxx.xxx
http://20.42.xxx.xxx
http://34.66.xxx.xxx
```

Each should show: **"Hello from Ubuntu + Apache2 (deployed with Terraform)"** plus the hostname. If a page doesn't load immediately, wait a minute — the startup script runs on first boot and `apt install apache2` takes a moment.

### Over SSH

```bash
# AWS (uses the EC2 key pair .pem file)
ssh -i my-terraform-key.pem ubuntu@3.91.xxx.xxx

# Azure (uses your ~/.ssh key)
ssh azureuser@20.42.xxx.xxx

# GCP (uses your ~/.ssh key)
ssh ubuntu@34.66.xxx.xxx
```

Once in, confirm Apache is running and enabled:

```bash
systemctl status apache2
# Active: active (running) ... enabled
```

To inspect the startup script's logs if something looks off: `sudo cat /var/log/cloud-init-output.log` on AWS/Azure, or `sudo journalctl -u google-startup-scripts` on GCP.

---

## 12. Step 9 — Push the Project to GitHub

### 12.1 Create the GitHub repository

On github.com: **New repository** → name it (e.g. `multicloud-terraform`) → leave it **empty** (no README, no .gitignore — the project already has both) → Create.

### 12.2 Initialize, commit, push

From inside the project folder (the one containing `main.tf`):

```bash
git init
git add .
git status            # sanity check — see 12.3 before committing!
git commit -m "Initial commit: multi-cloud Terraform (AWS, Azure, GCP)"
git branch -M main
git remote add origin git@github.com:YOUR_USERNAME/multicloud-terraform.git
git push -u origin main
```

Order matters: **commit before `git branch -M main` and before pushing.** If you push before any commit exists you'll get `error: src refspec main does not match any` — the branch doesn't exist until the first commit creates it.

### 12.3 Pre-commit sanity check

Before that first commit, confirm `git status` does **not** list any of:

- `terraform.tfstate` or `terraform.tfstate.backup`
- `terraform.tfvars` (only `terraform.tfvars.example` should appear)
- `.terraform/` directory
- any `.pem` or private key files

The `.gitignore` handles all of these, but verify — state and tfvars can contain secrets, and anything pushed to a public repo should be treated as leaked.

### 12.4 SSH vs HTTPS remotes

The `git@github.com:...` form requires an SSH key added to your GitHub account (**Settings → SSH and GPG keys → New SSH key**, paste the contents of `~/.ssh/id_rsa.pub`). If you get `Permission denied (publickey)`, either add the key or switch to HTTPS:

```bash
git remote set-url origin https://github.com/YOUR_USERNAME/multicloud-terraform.git
```

HTTPS pushes authenticate with your GitHub username plus a **personal access token** (not your password).

---

## 13. Step 10 — CI with GitHub Actions

The workflow at `.github/workflows/terraform.yml` runs automatically on every push and pull request to `main`. It performs two jobs on GitHub's runners:

1. **`terraform fmt -check -recursive`** — fails the build if any file isn't canonically formatted (fix locally with `terraform fmt -recursive`)
2. **`terraform init -backend=false` + `terraform validate`** — catches syntax and reference errors without touching any cloud

Check results under the **Actions** tab of your repo after pushing.

### Enabling the optional plan job

The workflow contains a commented-out `plan` job that runs a real `terraform plan` on pull requests. To enable it:

1. In your repo: **Settings → Secrets and variables → Actions → New repository secret**
2. Add: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `ARM_CLIENT_ID`, `ARM_CLIENT_SECRET`, `ARM_TENANT_ID`, `ARM_SUBSCRIPTION_ID`, and `GOOGLE_CREDENTIALS` (the JSON of a GCP service-account key)
3. Uncomment the `plan` job in `terraform.yml`, commit, push

The Azure secrets correspond to a **service principal** (`az ad sp create-for-rbac`), which is how CI authenticates non-interactively. A plan job also requires shared state — see the remote-backend note in [Next Steps](#19-next-steps-and-improvements).

---

## 14. Step 11 — Tear Everything Down

Cloud resources cost money while they exist (see [Cost Notes](#17-cost-notes)). When you're done:

```bash
terraform destroy
```

Review the destroy plan, type `yes`, and Terraform deletes everything it created in reverse dependency order — all three clouds, ~24 resources. Verify afterwards in each console (EC2 dashboard, Azure resource groups, GCP Compute Engine) that nothing lingers. To destroy a single cloud, use the same `-target` flags as in Step 7 with `terraform destroy`.

---

## 15. Understanding the Resources, Cloud by Cloud

The nine steps map to different resource types — and a few concepts simply don't exist on some clouds:

| Step | AWS | Azure | GCP |
|---|---|---|---|
| 1. VPC | `aws_vpc` | `azurerm_virtual_network` | `google_compute_network` |
| 2. Internet Gateway | `aws_internet_gateway` (explicit) | **built into every VNet** | **implicit** — referenced as `default-internet-gateway` |
| 3. Route table | `aws_route_table` | `azurerm_route_table` | `google_compute_route` (individual routes, no table object) |
| 4. Subnet | `aws_subnet` | `azurerm_subnet` | `google_compute_subnetwork` |
| 5. Association | `aws_route_table_association` | `azurerm_subnet_route_table_association` | **not needed** — routes apply network-wide |
| 6. Firewall | `aws_security_group` (attached to NIC) | `azurerm_network_security_group` (attached to NIC) | `google_compute_firewall` (matched by `target_tags = ["web"]`) |
| 7. NIC | `aws_network_interface` (standalone) | `azurerm_network_interface` (standalone) | **inline** — `network_interface` block inside the instance |
| 8. Elastic IP | `aws_eip` | `azurerm_public_ip` (Static, Standard SKU) | `google_compute_address` via `access_config.nat_ip` |
| 9. Ubuntu + Apache | `aws_instance` + `user_data` | `azurerm_linux_virtual_machine` + `custom_data` | `google_compute_instance` + `metadata_startup_script` |

Other differences to be aware of: Azure requires everything to live inside a **resource group** (`azurerm_resource_group.main`), which the other clouds have no equivalent of. AWS discovers the latest Ubuntu 22.04 AMI dynamically via a `data "aws_ami"` block filtered to Canonical's owner ID, while Azure and GCP reference named marketplace images. And on AWS the security group attaches to the NIC directly in the NIC resource, whereas Azure needs a separate association resource and GCP matches instances by network tag.

---

## 16. Troubleshooting

**`Error: No valid credential sources found` (AWS)** — run `aws configure`, or export `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`. Confirm with `aws sts get-caller-identity`.

**`Error: building account: could not acquire access token` (Azure)** — run `az login` again (tokens expire), and confirm `azure_subscription_id` in tfvars matches `az account show --query id -o tsv`.

**`Error: googleapi: Error 403: Compute Engine API has not been used` (GCP)** — enable it: `gcloud services enable compute.googleapis.com`, wait a minute, retry.

**`googleapi: Error 403 ... billing`** — the GCP project has no billing account linked. Link one in the console under Billing.

**`InvalidKeyPair.NotFound` (AWS)** — the `aws_key_name` in tfvars doesn't exist **in that region**. Key pairs are regional; create one in `us-east-1` (or your chosen region) and use its exact name.

**`src refspec main does not match any` (git)** — you tried to push before making any commit. Run `git add . && git commit -m "..."` first; the branch doesn't exist until the first commit.

**`Permission denied (publickey)` when pushing** — your SSH key isn't registered with GitHub. Add `~/.ssh/id_rsa.pub` under GitHub Settings → SSH keys, or switch the remote to HTTPS.

**Apache page doesn't load but SSH works** — the startup script may still be running (`sudo tail -f /var/log/cloud-init-output.log`), or `allowed_cidr` excludes the network you're browsing from (e.g. you set your home IP but are on mobile data).

**SSH times out everywhere** — your IP changed since you set `allowed_cidr`. Re-check with `curl ifconfig.me`, update tfvars, and run `terraform apply` (it updates only the firewall rules).

**`Error acquiring the state lock`** — a previous run crashed or another run is in progress. If you're certain nothing else is running: `terraform force-unlock <LOCK_ID>` (the ID is printed in the error).

**Plan wants to recreate the AWS instance on every run** — usually caused by editing `user_data` (the script content is hashed into the resource). That's expected behavior; user_data only runs at first boot, so changing it requires replacement.

---

## 17. Cost Notes

The sizes chosen are the smallest sensible options, but **none of this is guaranteed free**:

- **AWS** `t3.micro`: free-tier eligible for new accounts (750 hrs/month for 12 months); otherwise a few dollars/month. The Elastic IP is free **only while attached to a running instance** — AWS charges for idle EIPs.
- **Azure** `Standard_B1s`: free-tier eligible for new accounts for 12 months; otherwise ~$8–10/month. The Standard-SKU static public IP has a small hourly charge (~$3–4/month).
- **GCP** `e2-micro`: free-tier eligible in `us-central1`, `us-west1`, or `us-east1` (one instance per account); otherwise ~$6–7/month. A reserved static IP is free while attached, charged while idle.

Rule of thumb: all three combined cost well under $1/day. Still, **run `terraform destroy` when you're done experimenting** — forgotten lab resources are the classic surprise bill.

---

## 18. Security Checklist

- [ ] `allowed_cidr` set to your IP (`x.x.x.x/32`), not `0.0.0.0/0`, for anything beyond a short-lived lab
- [ ] `terraform.tfvars` and `*.tfstate` confirmed absent from `git status` before every commit
- [ ] AWS `.pem` file stored outside the repo with `chmod 400` permissions
- [ ] Cloud credentials never hard-coded in `.tf` files — always CLI auth, env vars, or CI secrets
- [ ] CI secrets stored as GitHub **repository secrets**, never in the workflow file itself
- [ ] Resources destroyed when the lab is finished

---

## 19. Next Steps and Improvements

Once the basics work, natural extensions of this project include:

**Remote state.** Local `terraform.tfstate` doesn't work for teams or CI. Move it to an S3 bucket (with DynamoDB locking), Azure Storage, or a GCS bucket by uncommenting and configuring the `backend` block in `main.tf`, then running `terraform init -migrate-state`.

**Modules.** Refactor each cloud's resources into a reusable module (`modules/aws-web/`, etc.) with its own variables and outputs, so you can stamp out multiple environments (dev/staging/prod) from the same code.

**HTTPS for real.** Port 443 is open, but Apache is only serving HTTP. Add a DNS record pointing at each IP and use Certbot/Let's Encrypt in the startup script — or put a cloud load balancer with a managed certificate in front.

**Workspaces or per-environment tfvars.** `terraform workspace new staging` plus `-var-file=staging.tfvars` gives you parallel environments without copying code.

**Policy and scanning.** Add `tflint` and `tfsec`/`checkov` steps to the CI workflow to catch misconfigurations (like `0.0.0.0/0` on port 22) automatically.

**Configuration management.** For anything more complex than one package, replace the bash startup script with cloud-init YAML, Ansible, or bake a custom image with Packer.