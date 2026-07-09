# How-To: Deploy an Ubuntu + Apache2 Web Server to AWS, Azure, GCP, and OCI with Terraform

A complete, step-by-step walkthrough of this project — from a blank machine and **no cloud accounts at all** to four running web servers, one on each major cloud, all managed from a single Terraform configuration and published to GitHub.

---

## Table of Contents

1. [What This Project Builds](#1-what-this-project-builds)
2. [How the Code Is Organized](#2-how-the-code-is-organized)
3. [Prerequisites](#3-prerequisites)
4. [Step 1 — Create Your Cloud Accounts](#4-step-1--create-your-cloud-accounts)
5. [Step 2 — Install Terraform](#5-step-2--install-terraform)
6. [Step 3 — Set Up Cloud Credentials](#6-step-3--set-up-cloud-credentials)
7. [Step 4 — Create an SSH Key](#7-step-4--create-an-ssh-key)
8. [Step 5 — Configure the Project](#8-step-5--configure-the-project)
9. [Step 6 — Initialize Terraform](#9-step-6--initialize-terraform)
10. [Step 7 — Plan and Review](#10-step-7--plan-and-review)
11. [Step 8 — Deploy](#11-step-8--deploy)
12. [Step 9 — Verify the Servers](#12-step-9--verify-the-servers)
13. [Step 10 — Push the Project to GitHub](#13-step-10--push-the-project-to-github)
14. [Step 11 — CI with GitHub Actions](#14-step-11--ci-with-github-actions)
15. [Step 12 — Tear Everything Down](#15-step-12--tear-everything-down)
16. [Understanding the Resources, Cloud by Cloud](#16-understanding-the-resources-cloud-by-cloud)
17. [Troubleshooting](#17-troubleshooting)
18. [Cost Notes](#18-cost-notes)
19. [Security Checklist](#19-security-checklist)
20. [Next Steps and Improvements](#20-next-steps-and-improvements)

---

## 1. What This Project Builds

The same nine-step web-server stack is created on **AWS**, **Azure**, **GCP**, and **OCI** (Oracle Cloud Infrastructure):

1. A VPC (virtual network; "VCN" on OCI) — an isolated private network in the cloud
2. An Internet Gateway — the door between that network and the internet
3. A custom route table — sends `0.0.0.0/0` (all traffic) out through the gateway
4. A subnet — a slice of the VPC's IP space where the server lives
5. A route-table association — attaches the route table to the subnet
6. A security group / firewall — allows inbound TCP on ports **22 (SSH), 80 (HTTP), 443 (HTTPS)**
7. A network interface with a **fixed private IP** inside the subnet
8. An **Elastic / static / reserved public IP** attached to that interface, so the address survives reboots
9. An **Ubuntu 22.04** virtual machine that installs and enables **Apache2** automatically at first boot

When `terraform apply` completes, you get four public IP addresses. Opening any of them in a browser shows an Apache welcome page served from that cloud.

The private IPs are deliberately distinct so nothing overlaps if you ever peer the networks:

| Cloud | VPC CIDR | Subnet CIDR | Server private IP |
|---|---|---|---|
| AWS | 10.0.0.0/16 | 10.0.1.0/24 | 10.0.1.50 |
| Azure | 10.1.0.0/16 | 10.1.1.0/24 | 10.1.1.50 |
| GCP | 10.2.0.0/16 (logical) | 10.2.1.0/24 | 10.2.1.50 |
| OCI | 10.3.0.0/16 | 10.3.1.0/24 | 10.3.1.50 |

---

## 2. How the Code Is Organized

```
multicloud-terraform/
├── main.tf                      # Terraform version, required providers, provider config
├── aws.tf                       # All AWS resources (steps 1–9)
├── azure.tf                     # All Azure resources (steps 1–9)
├── gcp.tf                       # All GCP resources (steps 1–9)
├── oci.tf                       # All OCI resources (steps 1–9)
├── variables.tf                 # Every input variable, with descriptions and defaults
├── outputs.tf                   # Public IPs and ready-made SSH commands
├── terraform.tfvars.example     # Template for your values (copy → terraform.tfvars)
├── HOWTO.md                     # This guide
├── scripts/
│   └── install_apache.sh        # One startup script shared by all four clouds
├── .gitignore                   # Keeps state files, tfvars, and keys out of git
├── .github/
│   └── workflows/
│       └── terraform.yml        # CI: terraform fmt + validate on every push/PR
└── README.md                    # Project overview
```

Terraform reads **every `.tf` file in the directory** and merges them into one configuration — the split into `aws.tf` / `azure.tf` / `gcp.tf` / `oci.tf` is purely for human readability. You could concatenate them into a single `main.tf` and Terraform would behave identically.

Key design choices worth knowing:

- **One shared startup script.** `scripts/install_apache.sh` is referenced by all four VMs via `file("${path.module}/scripts/install_apache.sh")`. AWS passes it as `user_data`, Azure as base64-encoded `custom_data`, GCP as `metadata_startup_script`, and OCI as base64-encoded `user_data` in instance metadata. Change Apache config in one place and all four clouds pick it up.
- **`allowed_cidr` variable.** All firewall rules read from a single variable so you can lock ports 22/80/443 down to your own IP in one line.
- **Version pins.** `main.tf` pins provider major versions (`aws ~> 5.0`, `azurerm ~> 3.100`, `google ~> 5.0`, `oci ~> 5.0`) so a provider upgrade can't silently break the config.

---

## 3. Prerequisites

You need, in total:

- A machine with a terminal (Linux, macOS, or Windows with WSL/PowerShell)
- An **email address** you control (ideally one per cloud provider — see Step 1)
- A **credit or debit card** — all four clouds require one at signup, even for free tiers
- A **phone number** capable of receiving SMS or voice calls (identity verification)
- **Terraform >= 1.5** (installed in Step 2)
- **Git** and a **GitHub account** (for Steps 10–11)

Accounts, credentials, and SSH keys are all created in Steps 1–4. You do *not* have to deploy to all four clouds — see [Deploying only some clouds](#deploying-only-some-clouds) in Step 5.

---

## 4. Step 1 — Create Your Cloud Accounts

If you already have accounts on all four clouds, skim this step to confirm the post-signup setup (IAM user on AWS, subscription on Azure, project + billing + API on GCP, API signing key on OCI) and move on. Otherwise, work through each provider below. Signup on each takes roughly 10–15 minutes.

> **Before you start, three universal rules:**
> 1. **A card is required everywhere, but nothing in this project charges beyond pennies if you destroy resources when done.** All four clouds place a small temporary authorization hold ($1 or so) to verify the card; it disappears in a few days.
> 2. **Use a strong, unique password and enable multi-factor authentication (MFA) immediately** on every account. Cloud accounts with a payment method attached are prime targets for cryptomining hijacks.
> 3. **Never do daily work as the account owner/root identity.** Each section below creates or configures a limited working identity for Terraform.

### 4.1 AWS Account

**A. Sign up**

1. Go to **https://aws.amazon.com** and click **Create an AWS Account**.
2. Enter your **email address** and choose an **AWS account name** (e.g. `yourname-lab`). Click **Verify email address** — AWS sends a code; enter it.
3. Create the **root user password**. The "root user" is the account owner identity — you'll lock it away shortly.
4. Choose account type: **Personal** (unless this is for a company).
5. Enter your **contact information** (name, address, phone).
6. Enter your **credit/debit card**. AWS places a ~$1 temporary hold to verify it.
7. **Phone verification:** enter your number, receive an SMS or voice call, type the code shown.
8. Choose a **Support plan**: select **Basic support – Free**.
9. Click **Complete sign up**. Activation is usually instant but can take a few minutes; you'll get a confirmation email.

**B. Secure the root user (do this first, before anything else)**

1. Sign in to **https://console.aws.amazon.com** as the root user.
2. Click your account name (top right) → **Security credentials**.
3. Under **Multi-factor authentication (MFA)**, click **Assign MFA device** → choose **Authenticator app** → scan the QR code with Google Authenticator, Authy, 1Password, etc. → enter two consecutive codes.
4. **Never create access keys for the root user.**

**C. Create an IAM user for Terraform**

Terraform should authenticate as a limited IAM user, not root:

1. In the console search bar, type **IAM** and open it.
2. **Users → Create user**. Name it `terraform` (or your name).
3. Skip console access (this user only needs programmatic access), or enable it if you also want to log in as this user — your choice.
4. **Set permissions → Attach policies directly** → check **AdministratorAccess** (fine for a personal lab; in a company, scope this down to EC2/VPC permissions).
5. **Create user**.
6. Open the new user → **Security credentials** tab → **Create access key** → use case: **Command Line Interface (CLI)** → acknowledge → **Create access key**.
7. **Copy the Access key ID and Secret access key now** (or download the .csv). The secret is shown exactly once. Store both in a password manager — these are the values `aws configure` asks for in Step 3.

**D. Free tier notes**

New AWS accounts get 12 months of free tier, which includes 750 hours/month of `t3.micro` (or `t2.micro` in some regions) — enough to run this project's instance continuously for free. Check current terms at https://aws.amazon.com/free.

### 4.2 Azure Account

**A. Get a Microsoft account (if you don't have one)**

Azure sign-in uses a Microsoft account (outlook.com, hotmail.com, or any email registered with Microsoft). If needed, create one at **https://account.microsoft.com** → **Create a Microsoft account**.

**B. Sign up for Azure**

1. Go to **https://azure.microsoft.com/free** and click **Start free** (or **Try Azure for free**).
2. Sign in with your Microsoft account.
3. Fill in your **profile**: country/region, first/last name, email, phone.
4. **Identity verification by phone:** receive a code via SMS or call, enter it.
5. **Identity verification by card:** enter your credit/debit card. A small temporary hold verifies it.
6. Accept the **customer agreement** and click **Sign up**.

The free account currently includes **$200 of credit for the first 30 days** plus 12 months of selected free services (including 750 hrs/month of B1s Linux VMs — exactly what this project uses). After the $200/30 days, nothing is charged unless you explicitly **upgrade to pay-as-you-go** — Azure asks before billing you. Check current terms at https://azure.microsoft.com/free.

**C. Confirm your subscription**

Azure organizes everything under a **subscription** — the billing container Terraform deploys into. Signup creates one automatically (named "Azure subscription 1" or "Free Trial").

1. Go to **https://portal.azure.com**.
2. Search **Subscriptions** in the top bar and open it.
3. You should see your subscription listed with a **Subscription ID** (a GUID). This is the value `azure_subscription_id` in `terraform.tfvars`. You'll also fetch it by CLI in Step 3.

**D. Enable MFA**

1. Go to **https://account.microsoft.com/security** (personal Microsoft account) → **Advanced security options** → turn on **Two-step verification**, and add an authenticator app.

**E. (Optional, for CI later) Service principal**

Interactive `az login` is enough for Steps 3–9. If you later enable the CI plan job (Step 11), you'll create a service principal — a non-interactive identity — with:

```bash
az ad sp create-for-rbac --name terraform-ci --role Contributor \
  --scopes /subscriptions/<YOUR_SUBSCRIPTION_ID>
```

Save the returned `appId` (client ID), `password` (client secret), and `tenant` — they map to the `ARM_*` GitHub secrets.

### 4.3 GCP Account

**A. Get a Google account (if you don't have one)**

Any Gmail or Google Workspace account works. Create one at **https://accounts.google.com/signup** if needed.

**B. Sign up for Google Cloud**

1. Go to **https://cloud.google.com/free** and click **Get started for free**.
2. Sign in with your Google account.
3. Choose your **country**, agree to the terms.
4. **Verify your identity and payment:** account type **Individual**, enter your name, address, and **credit/debit card**. Google places a small temporary hold.
5. Click **Start my free trial**.

New accounts get **$300 of credit valid for 90 days**, and separately an **Always Free tier** that includes one `e2-micro` instance per month in `us-central1`, `us-west1`, or `us-east1` — this project's GCP instance qualifies if you keep the default region. The free trial does **not** auto-charge when credits run out; you must explicitly activate full billing. Check current terms at https://cloud.google.com/free.

**C. Create a project**

GCP organizes everything into **projects** (the rough equivalent of an Azure subscription). Signup creates a default "My First Project," but a dedicated one is cleaner:

1. In **https://console.cloud.google.com**, click the project dropdown (top bar) → **New Project**.
2. Name it (e.g. `multicloud-lab`). Google generates a **Project ID** like `multicloud-lab-448210` — you can edit it *only at creation time*. **Write down the Project ID** (not the name): it's the `gcp_project_id` value in `terraform.tfvars`.
3. Click **Create**, then select the new project in the dropdown.

**D. Confirm billing is linked**

1. Navigation menu (☰) → **Billing**.
2. If the project shows "This project has no billing account," click **Link a billing account** and select the one created at signup. Terraform cannot create Compute resources in an unbilled project.

**E. Enable the Compute Engine API**

Every GCP API is off by default per project:

1. Navigation menu → **APIs & Services → Library**.
2. Search **Compute Engine API** → open it → **Enable**. (Or wait for Step 3 and run `gcloud services enable compute.googleapis.com`.)

**F. Enable MFA**

Go to **https://myaccount.google.com/security** → **2-Step Verification** → turn on and add an authenticator app or security key.

### 4.4 OCI (Oracle Cloud) Account

**A. Sign up**

1. Go to **https://www.oracle.com/cloud/free** and click **Start for free**.
2. Enter your **country**, **name**, and **email address**. Click **Verify my email** — Oracle sends a code/link; confirm it.
3. Set your **password**.
4. Choose a **Cloud Account Name** (also called the **tenancy** name, e.g. `yournamelab`). This is your account's namespace — lowercase letters and numbers only, and it appears in your sign-in URL. Write it down.
5. Choose your **Home Region** — e.g. **US East (Ashburn)** = `us-ashburn-1`. ⚠️ **The home region is permanent and cannot be changed later.** Pick one close to you and note its identifier: it's the `oci_region` value in `terraform.tfvars`. Some Always Free capacity (especially Arm shapes) varies by region, so a major region like Ashburn or Frankfurt is a safe pick.
6. Enter your **address** and complete **phone verification** (SMS code).
7. Enter your **credit/debit card**. Oracle places a small temporary hold to verify it. Prepaid/virtual cards are frequently rejected — use a real credit or debit card.
8. Accept the agreement and click **Start my free trial**. Provisioning the tenancy can take a few minutes up to an hour; you'll get a "Your account is ready" email with your sign-in link.

The free tier is two things combined: a **$300 trial credit valid for 30 days**, plus the **Always Free** tier that never expires — including two `VM.Standard.E2.1.Micro` AMD instances *and* up to 4 OCPUs / 24 GB RAM of `VM.Standard.A1.Flex` Arm instances. This project's default shape (`VM.Standard.E2.1.Micro`) is Always Free. When the trial ends, the account continues in Always Free mode and **cannot be charged** unless you explicitly upgrade to paid. Check current terms at https://www.oracle.com/cloud/free.

**B. First sign-in and MFA**

1. Sign in at **https://cloud.oracle.com** — enter your **Cloud Account Name** (tenancy) first, then your email/password.
2. Recent OCI tenancies **enforce MFA enrollment at first login** — you'll be prompted to set up Oracle Mobile Authenticator or another authenticator app. Complete it.

**C. Collect the OCIDs Terraform needs**

OCI identifies everything by **OCID** (Oracle Cloud ID) — long strings like `ocid1.tenancy.oc1..aaaa...`. Terraform needs two of them plus a compartment:

1. **Tenancy OCID:** click the **Profile icon** (top right) → **Tenancy: \<name\>** → copy the **OCID** field. → `oci_tenancy_ocid`
2. **User OCID:** Profile icon → **My profile** → copy the **OCID**. → `oci_user_ocid`
3. **Compartment:** compartments are OCI's folders for resources (comparable to a GCP project). For a lab you can deploy straight into the **root compartment** — its OCID *is* the tenancy OCID. Cleaner: create one via ☰ → **Identity & Security → Compartments → Create Compartment**, name it `multicloud-lab`, then copy its OCID. → `oci_compartment_ocid`

**D. Create an API signing key**

Unlike the other three clouds, Terraform authenticates to OCI with an **RSA API signing key** attached to your user, not a CLI login session:

1. Profile icon → **My profile** → **API keys** (left menu) → **Add API key**.
2. Choose **Generate API key pair** → click **Download private key**. Save it as `~/.oci/oci_api_key.pem` (create the `~/.oci` folder if needed) and restrict permissions:
   ```bash
   mkdir -p ~/.oci
   mv ~/Downloads/*.pem ~/.oci/oci_api_key.pem
   chmod 600 ~/.oci/oci_api_key.pem
   ```
3. Click **Add**. OCI shows a **Configuration file preview** containing your `user` OCID, `tenancy` OCID, `region`, and — critically — the key's **fingerprint** (format `aa:bb:cc:...`). Copy the whole block into your notes. → the fingerprint is `oci_fingerprint`
4. The private key file path is `oci_private_key_path` in `terraform.tfvars` (default already matches `~/.oci/oci_api_key.pem`).

That's all four OCI values Terraform needs: tenancy OCID, user OCID, fingerprint, and private key path (plus region and compartment).

### 4.5 Account-creation checklist

Before moving to Step 2, confirm:

- [ ] AWS: account active, root MFA on, IAM user `terraform` created, **access key ID + secret saved**
- [ ] AWS: you know which **region** you'll use (default in this project: `us-east-1`)
- [ ] Azure: subscription visible in the portal, **Subscription ID noted**, MFA on
- [ ] GCP: project created, **Project ID noted**, billing linked, **Compute Engine API enabled**, 2-Step Verification on
- [ ] OCI: tenancy active, MFA enrolled, **tenancy OCID + user OCID + fingerprint noted**, private key at `~/.oci/oci_api_key.pem` with `chmod 600`, **home region noted**, compartment chosen
- [ ] All secrets stored in a password manager, none in plain-text files or the project folder

---

## 5. Step 2 — Install Terraform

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

## 6. Step 3 — Set Up Cloud Credentials

Terraform authenticates to AWS, Azure, and GCP the same way each cloud's own CLI does; OCI uses the API signing key from Step 1 directly. Configure whichever clouds you plan to deploy to.

### 6.1 AWS

Install the AWS CLI, then configure it with the **IAM user's access key** from Step 1 (never the root user's):

```bash
aws configure
# AWS Access Key ID:     <IAM user access key from Step 1C>
# AWS Secret Access Key: <shown once at key creation>
# Default region name:   us-east-1
# Default output format: json
```

Verify:

```bash
aws sts get-caller-identity
# the "Arn" should end in :user/terraform — not :root
```

You also need an **EC2 key pair** in the region you'll deploy to. If you don't have one:

```bash
aws ec2 create-key-pair --key-name my-terraform-key \
  --query 'KeyMaterial' --output text > my-terraform-key.pem
chmod 400 my-terraform-key.pem
```

Keep the `.pem` file safe — it's the private key for SSH-ing into the AWS server, and AWS never shows it again. Note the key *name* (`my-terraform-key`); you'll put it in `terraform.tfvars`.

### 6.2 Azure

Install the Azure CLI, then:

```bash
az login
```

A browser window opens; sign in with the Microsoft account from Step 1. Then find your subscription ID:

```bash
az account show --query id -o tsv
```

Copy that GUID — it goes into `terraform.tfvars` as `azure_subscription_id`.

### 6.3 GCP

Install the gcloud CLI, then:

```bash
gcloud auth application-default login
gcloud config set project YOUR_PROJECT_ID
```

If you didn't enable the Compute Engine API in the console (Step 1E), do it now:

```bash
gcloud services enable compute.googleapis.com
```

Your project ID (not the project *name* — the ID, e.g. `multicloud-lab-448210`) goes into `terraform.tfvars` as `gcp_project_id`.

### 6.4 OCI

No CLI is required — the Terraform provider authenticates directly with the API signing key from Step 1 (4.4D). The provider block in `main.tf` reads five variables you'll fill into `terraform.tfvars` in Step 5:

```hcl
oci_tenancy_ocid     # Profile → Tenancy → OCID
oci_user_ocid        # Profile → My profile → OCID
oci_fingerprint      # shown when you added the API key
oci_private_key_path # e.g. ~/.oci/oci_api_key.pem
oci_region           # your home region, e.g. us-ashburn-1
```

Optionally install the OCI CLI (`bash -c "$(curl -L https://raw.githubusercontent.com/oracle/oci-cli/master/scripts/install/install.sh)"`) and run `oci setup config` — it can generate the same key/config for you — but it's not needed for this project. To sanity-check your key setup without the CLI, `terraform plan` in Step 7 will fail fast with a clear 401 if any of the five values is wrong.

> **Note on the full apply:** because all four providers are declared in one configuration, `terraform plan`/`apply` without targets needs valid credentials for **all four** clouds. If you only want some of them, use `-target` (Step 5) or delete the unused clouds' `.tf` files and their provider/variable blocks.

---

## 7. Step 4 — Create an SSH Key

The Azure, GCP, and OCI VMs receive your SSH *public* key at creation time (AWS uses the EC2 key pair instead). If you don't already have one at `~/.ssh/id_rsa.pub`:

```bash
ssh-keygen -t rsa -b 4096 -C "you@example.com"
# press Enter to accept the default path, optionally set a passphrase
```

Confirm the public key exists:

```bash
cat ~/.ssh/id_rsa.pub
```

If your key lives somewhere else (or you use ed25519 — note Azure's `azurerm_linux_virtual_machine` requires an RSA key for `admin_ssh_key`), set `ssh_public_key_path` accordingly in `terraform.tfvars`. This SSH key pair is separate from the OCI *API signing* key — one logs into servers, the other authenticates Terraform to Oracle's API.

---

## 8. Step 5 — Configure the Project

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
aws_key_name      = "my-terraform-key"    # ← the EC2 key pair NAME from Step 3
aws_instance_type = "t3.micro"

# Azure
azure_subscription_id = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"  # ← from az account show
azure_location        = "East US"
azure_vm_size         = "Standard_B1s"
azure_admin_username  = "azureuser"

# GCP
gcp_project_id   = "multicloud-lab-448210"  # ← project ID, not name
gcp_region       = "us-central1"
gcp_zone         = "us-central1-a"
gcp_machine_type = "e2-micro"

# OCI
oci_tenancy_ocid     = "ocid1.tenancy.oc1..aaaa..."      # ← Profile → Tenancy
oci_user_ocid        = "ocid1.user.oc1..aaaa..."         # ← Profile → My profile
oci_fingerprint      = "aa:bb:cc:dd:ee:ff:..."           # ← from the API key you added
oci_private_key_path = "~/.oci/oci_api_key.pem"
oci_region           = "us-ashburn-1"                    # ← your home region
oci_compartment_ocid = "ocid1.compartment.oc1..aaaa..."  # ← or the tenancy OCID for root
oci_shape            = "VM.Standard.E2.1.Micro"          # Always Free eligible
```

To find your public IP for `allowed_cidr`:

```bash
curl -s ifconfig.me
# e.g. 203.0.113.7  →  allowed_cidr = "203.0.113.7/32"
```

`terraform.tfvars` is listed in `.gitignore` and will never be committed. That's intentional — it contains your subscription ID, OCIDs, and key fingerprint and reflects your environment.

> **Arm alternative on OCI:** if `VM.Standard.E2.1.Micro` has no capacity in your region (common — see Troubleshooting), switch to the Always Free Arm shape by setting `oci_shape = "VM.Standard.A1.Flex"`. The config automatically adds a `shape_config` block (1 OCPU / 6 GB by default, adjustable via `oci_flex_ocpus` / `oci_flex_memory_gb`).

### Deploying only some clouds

You do not have to deploy all four platforms at once. There are three ways to run just one (say, only `aws.tf` or only `gcp.tf`), from quickest to cleanest.

#### Option 1 — Resource targeting (no changes to the code)

Tell Terraform to apply only one cloud's instance; it automatically pulls in everything that instance depends on (VPC, subnet, security group, IP, etc.):

```bash
# AWS only
terraform apply -target=aws_instance.web -target=aws_eip.web

# Azure only
terraform apply -target=azurerm_linux_virtual_machine.web

# GCP only
terraform apply -target=google_compute_instance.web

# OCI only (targets the reserved IP, which depends on the instance)
terraform apply -target=oci_core_public_ip.web
```

The same `-target` flags work with `terraform destroy` to tear down just that cloud.

Two caveats:

1. **All four providers still initialize, and all required variables must have values.** Terraform loads the whole configuration even when targeting, so `terraform.tfvars` must contain *something* for the other clouds' required variables (`azure_subscription_id`, the OCI OCIDs, `aws_key_name`, `gcp_project_id`). Placeholder values like `"unused"` are fine — targeted runs never contact those clouds.
2. Terraform prints a warning that `-target` is intended for exceptional situations. That's fine for a lab; it's a hint that if you *always* deploy clouds separately, Option 3 is the right structure.

#### Option 2 — Disable the files you don't want (quick and dirty)

Terraform only reads files ending in `.tf`, so renaming a file excludes it:

```bash
mv azure.tf azure.tf.disabled
mv gcp.tf   gcp.tf.disabled
mv oci.tf   oci.tf.disabled
terraform apply        # AWS only
```

You must *also* comment out or remove the disabled clouds' provider blocks in `main.tf`, their outputs in `outputs.tf`, and their required variables in `variables.tf` — otherwise `terraform validate` fails on dangling references. Restore by renaming back. Workable for a one-off, but it's easy to leave the project in a broken half-state, so prefer Option 1 or 3.

#### Option 3 — One folder per cloud (the proper structure for independent deploys)

If deploying clouds separately is your normal workflow rather than the exception, restructure into per-cloud root modules:

```
multicloud-terraform/
├── aws/     → main.tf, aws.tf, variables.tf, outputs.tf, terraform.tfvars
├── azure/   → ...
├── gcp/     → ...
├── oci/     → ...
└── scripts/install_apache.sh   (shared, referenced via ../scripts/)
```

Each folder has its own provider, variables, and — crucially — its own **state file**. Then:

```bash
cd aws && terraform init && terraform apply     # touches only AWS
cd ../gcp && terraform init && terraform apply  # touches only GCP
```

No other clouds' credentials are needed, no targeting warnings, and destroying one cloud can't possibly affect another. The tradeoff is four separate `init`/`apply`/`destroy` cycles and four state files to manage.

**Recommendation:** use Option 1 while experimenting; move to Option 3 once single-cloud deploys become routine.

---

## 9. Step 6 — Initialize Terraform

From the project directory:

```bash
terraform init
```

This downloads the four provider plugins (AWS, AzureRM, Google, OCI) into `.terraform/` and writes a `.terraform.lock.hcl` dependency lock file. Expected output ends with:

```
Terraform has been successfully initialized!
```

Then check formatting and validity — the same checks CI runs:

```bash
terraform fmt -recursive     # auto-formats all .tf files
terraform validate           # checks syntax and internal consistency
```

---

## 10. Step 7 — Plan and Review

```bash
terraform plan
```

Terraform contacts each cloud, compares desired state (your `.tf` files) against reality (nothing yet), and prints an execution plan. Read it — this is the whole point of Terraform. You should see roughly:

- **AWS:** ~9 resources (VPC, IGW, route table, subnet, association, security group, NIC, EIP, instance)
- **Azure:** ~10 resources (resource group, VNet, route table, subnet, association, NSG, public IP, NIC, NSG association, VM)
- **GCP:** ~5 resources (network, route, subnetwork, firewall, address, instance)
- **OCI:** ~10 resources (VCN, IGW, route table, subnet, NSG, 4 NSG rules, instance, reserved public IP)

The summary line will read something like `Plan: 34 to add, 0 to change, 0 to destroy.` If the plan shows errors, fix them now — nothing has been created yet. Optionally save the plan and apply exactly what was reviewed:

```bash
terraform plan -out=tfplan
terraform apply tfplan
```

---

## 11. Step 8 — Deploy

```bash
terraform apply
```

Terraform re-plans, then asks:

```
Do you want to perform these actions?
  Enter a value: yes
```

Type `yes`. Provisioning takes roughly 2–5 minutes (the Azure VM is usually the slowest; the OCI reserved IP attaches last, after the instance is up). On success you'll see the outputs:

```
Outputs:

aws_public_ip     = "3.91.xxx.xxx"
aws_ssh_command   = "ssh -i <your-key.pem> ubuntu@3.91.xxx.xxx"
azure_public_ip   = "20.42.xxx.xxx"
azure_ssh_command = "ssh azureuser@20.42.xxx.xxx"
gcp_public_ip     = "34.66.xxx.xxx"
gcp_ssh_command   = "ssh ubuntu@34.66.xxx.xxx"
oci_public_ip     = "129.213.xxx.xxx"
oci_ssh_command   = "ssh ubuntu@129.213.xxx.xxx"
```

You can reprint these anytime with `terraform output`.

Terraform also writes `terraform.tfstate` — its record of everything it created. **This file is the source of truth; never delete or hand-edit it, and never commit it** (it can contain sensitive values; the `.gitignore` already excludes it).

---

## 12. Step 9 — Verify the Servers

### In a browser

Open each public IP:

```
http://3.91.xxx.xxx      (AWS)
http://20.42.xxx.xxx     (Azure)
http://34.66.xxx.xxx     (GCP)
http://129.213.xxx.xxx   (OCI)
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

# OCI (uses your ~/.ssh key; Ubuntu images default to the "ubuntu" user)
ssh ubuntu@129.213.xxx.xxx
```

Once in, confirm Apache is running and enabled:

```bash
systemctl status apache2
# Active: active (running) ... enabled
```

To inspect the startup script's logs if something looks off: `sudo cat /var/log/cloud-init-output.log` on AWS/Azure/OCI, or `sudo journalctl -u google-startup-scripts` on GCP.

> **OCI note:** if Apache responds locally (`curl localhost` over SSH works) but not from your browser, the culprit is almost always Ubuntu's **on-instance iptables rules** that OCI images ship with — see Troubleshooting.

---

## 13. Step 10 — Push the Project to GitHub

### 13.1 Create the GitHub repository

On github.com: **New repository** → name it (e.g. `multicloud-terraform`) → leave it **empty** (no README, no .gitignore — the project already has both) → Create.

### 13.2 Initialize, commit, push

From inside the project folder (the one containing `main.tf`):

```bash
git init
git add .
git status            # sanity check — see 13.3 before committing!
git commit -m "Initial commit: multi-cloud Terraform (AWS, Azure, GCP, OCI)"
git branch -M main
git remote add origin git@github.com:YOUR_USERNAME/multicloud-terraform.git
git push -u origin main
```

Order matters: **commit before `git branch -M main` and before pushing.** If you push before any commit exists you'll get `error: src refspec main does not match any` — the branch doesn't exist until the first commit creates it.

### 13.3 Pre-commit sanity check

Before that first commit, confirm `git status` does **not** list any of:

- `terraform.tfstate` or `terraform.tfstate.backup`
- `terraform.tfvars` (only `terraform.tfvars.example` should appear)
- `.terraform/` directory
- any `.pem` or private key files — including the **OCI API key** (keep it in `~/.oci/`, outside the repo)

The `.gitignore` handles all of these, but verify — state and tfvars can contain secrets, and anything pushed to a public repo should be treated as leaked.

### 13.4 SSH vs HTTPS remotes

The `git@github.com:...` form requires an SSH key added to your GitHub account (**Settings → SSH and GPG keys → New SSH key**, paste the contents of `~/.ssh/id_rsa.pub`). If you get `Permission denied (publickey)`, either add the key or switch to HTTPS:

```bash
git remote set-url origin https://github.com/YOUR_USERNAME/multicloud-terraform.git
```

HTTPS pushes authenticate with your GitHub username plus a **personal access token** (not your password).

---

## 14. Step 11 — CI with GitHub Actions

The workflow at `.github/workflows/terraform.yml` runs automatically on every push and pull request to `main`. It performs two jobs on GitHub's runners:

1. **`terraform fmt -check -recursive`** — fails the build if any file isn't canonically formatted (fix locally with `terraform fmt -recursive`)
2. **`terraform init -backend=false` + `terraform validate`** — catches syntax and reference errors without touching any cloud

Check results under the **Actions** tab of your repo after pushing.

### Enabling the optional plan job

The workflow contains a commented-out `plan` job that runs a real `terraform plan` on pull requests. To enable it:

1. In your repo: **Settings → Secrets and variables → Actions → New repository secret**
2. Add: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `ARM_CLIENT_ID`, `ARM_CLIENT_SECRET`, `ARM_TENANT_ID`, `ARM_SUBSCRIPTION_ID`, `GOOGLE_CREDENTIALS` (the JSON of a GCP service-account key), plus `OCI_TENANCY_OCID`, `OCI_USER_OCID`, `OCI_FINGERPRINT`, `OCI_COMPARTMENT_OCID`, and `OCI_PRIVATE_KEY` (the full PEM contents)
3. Uncomment the `plan` job in `terraform.yml`, commit, push. For OCI, the workflow writes the `OCI_PRIVATE_KEY` secret to a file in a step and points `TF_VAR_oci_private_key_path` at it (see the comments in the workflow file).

The Azure secrets correspond to the **service principal** from Step 1 (4.2E). A plan job also requires shared state — see the remote-backend note in [Next Steps](#20-next-steps-and-improvements).

---

## 15. Step 12 — Tear Everything Down

Cloud resources cost money while they exist (see [Cost Notes](#18-cost-notes)). When you're done:

```bash
terraform destroy
```

Review the destroy plan, type `yes`, and Terraform deletes everything it created in reverse dependency order — all four clouds, ~34 resources. Verify afterwards in each console (EC2 dashboard, Azure resource groups, GCP Compute Engine, OCI Compute → Instances) that nothing lingers. To destroy a single cloud, use the same `-target` flags as in Step 5 with `terraform destroy`.

---

## 16. Understanding the Resources, Cloud by Cloud

The nine steps map to different resource types — and a few concepts simply don't exist on some clouds:

| Step | AWS | Azure | GCP | OCI |
|---|---|---|---|---|
| 1. VPC | `aws_vpc` | `azurerm_virtual_network` | `google_compute_network` | `oci_core_vcn` |
| 2. Internet Gateway | `aws_internet_gateway` (explicit) | **built into every VNet** | **implicit** (`default-internet-gateway`) | `oci_core_internet_gateway` (explicit) |
| 3. Route table | `aws_route_table` | `azurerm_route_table` | `google_compute_route` (no table object) | `oci_core_route_table` |
| 4. Subnet | `aws_subnet` | `azurerm_subnet` | `google_compute_subnetwork` | `oci_core_subnet` |
| 5. Association | `aws_route_table_association` | `azurerm_subnet_route_table_association` | **not needed** (network-wide) | **inline** — `route_table_id` on the subnet |
| 6. Firewall | `aws_security_group` (on NIC) | `azurerm_network_security_group` (on NIC) | `google_compute_firewall` (by tag) | `oci_core_network_security_group` + rule resources (on VNIC) |
| 7. NIC | `aws_network_interface` (standalone) | `azurerm_network_interface` (standalone) | **inline** in the instance | **inline** — `create_vnic_details` in the instance |
| 8. Elastic IP | `aws_eip` | `azurerm_public_ip` (Static) | `google_compute_address` | `oci_core_public_ip` (`lifetime = "RESERVED"`) |
| 9. Ubuntu + Apache | `aws_instance` + `user_data` | `azurerm_linux_virtual_machine` + `custom_data` | `google_compute_instance` + `metadata_startup_script` | `oci_core_instance` + `user_data` metadata |

Other differences to be aware of: Azure requires everything to live inside a **resource group**, while OCI requires everything to live inside a **compartment** — related concepts the other two clouds lack. AWS discovers the latest Ubuntu AMI dynamically via a `data "aws_ami"` block; OCI does the same with `data "oci_core_images"` filtered to Canonical Ubuntu 22.04 and the chosen shape. OCI's NSG rules are separate resources (one per port) rather than inline blocks. And OCI's reserved public IP attaches to the *private IP object* of the instance's VNIC, which requires two data-source lookups after the instance exists — that's why `oci.tf` has `oci_core_vnic_attachments` and `oci_core_private_ips` data sources. One more OCI subtlety: subnets also carry a default **security list**; traffic is allowed if *either* the security list *or* the VNIC's NSG permits it, so the project's NSG rules are sufficient on their own.

---

## 17. Troubleshooting

**`Error: No valid credential sources found` (AWS)** — run `aws configure`, or export `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`. Confirm with `aws sts get-caller-identity`.

**AWS signup stuck at "Your account is being activated"** — activation occasionally takes up to 24 hours, especially if card or phone verification needed manual review. Check your email for requests from AWS.

**`Error: building account: could not acquire access token` (Azure)** — run `az login` again (tokens expire), and confirm `azure_subscription_id` in tfvars matches `az account show --query id -o tsv`.

**Azure: "No subscriptions found" after login** — the Microsoft account you logged in with isn't the one that signed up for Azure, or signup didn't complete. Check https://portal.azure.com → Subscriptions with the right account.

**`Error: googleapi: Error 403: Compute Engine API has not been used` (GCP)** — enable it: `gcloud services enable compute.googleapis.com`, wait a minute, retry.

**`googleapi: Error 403 ... billing`** — the GCP project has no billing account linked. Link one in the console under Billing (see Step 1, 4.3D).

**`401-NotAuthenticated` (OCI)** — one of the five auth values is wrong. The usual suspects, in order: the **fingerprint** doesn't match the uploaded key (re-check under My profile → API keys), the **private key path** is wrong or the file has a passphrase (this setup expects an unencrypted key), the **user/tenancy OCID** was copied incompletely, or `oci_region` isn't your home region.

**`404-NotAuthorizedOrNotFound` (OCI)** — usually the `oci_compartment_ocid` is wrong, or your user lacks policy rights in that compartment. For a lab, use the tenancy OCID as the compartment (root) — the default admin user always has rights there.

**`Out of host capacity` (OCI)** — the classic OCI free-tier error: no `VM.Standard.E2.1.Micro` (or A1.Flex) capacity in your region's availability domain right now. Options: retry later (capacity fluctuates), switch `oci_shape` between `VM.Standard.E2.1.Micro` and `VM.Standard.A1.Flex`, or upgrade to pay-as-you-go (Always Free instances get priority capacity on upgraded accounts while remaining free).

**OCI: browser can't reach Apache but SSH works and `curl localhost` succeeds** — Oracle's Ubuntu images ship with restrictive **iptables rules inside the OS** (beyond the cloud firewall). Fix on the instance:
```bash
sudo iptables -I INPUT 5 -p tcp --dport 80 -j ACCEPT
sudo iptables -I INPUT 6 -p tcp --dport 443 -j ACCEPT
sudo netfilter-persistent save
```
(Or add those lines to `scripts/install_apache.sh` so it's handled at boot.)

**`InvalidKeyPair.NotFound` (AWS)** — the `aws_key_name` in tfvars doesn't exist **in that region**. Key pairs are regional; create one in `us-east-1` (or your chosen region) and use its exact name.

**AWS `VcpuLimitExceeded` or Azure quota errors on brand-new accounts** — very new accounts sometimes have low default quotas. Request an increase (AWS: Service Quotas console; Azure: Subscription → Usage + quotas) or try a different region.

**`src refspec main does not match any` (git)** — you tried to push before making any commit. Run `git add . && git commit -m "..."` first; the branch doesn't exist until the first commit.

**`Permission denied (publickey)` when pushing** — your SSH key isn't registered with GitHub. Add `~/.ssh/id_rsa.pub` under GitHub Settings → SSH keys, or switch the remote to HTTPS.

**Apache page doesn't load but SSH works (any cloud)** — the startup script may still be running (`sudo tail -f /var/log/cloud-init-output.log`), or `allowed_cidr` excludes the network you're browsing from (e.g. you set your home IP but are on mobile data). On OCI, also see the iptables entry above.

**SSH times out everywhere** — your IP changed since you set `allowed_cidr`. Re-check with `curl ifconfig.me`, update tfvars, and run `terraform apply` (it updates only the firewall rules).

**`Error acquiring the state lock`** — a previous run crashed or another run is in progress. If you're certain nothing else is running: `terraform force-unlock <LOCK_ID>` (the ID is printed in the error).

**Plan wants to recreate the AWS instance on every run** — usually caused by editing `user_data` (the script content is hashed into the resource). That's expected behavior; user_data only runs at first boot, so changing it requires replacement.

---

## 18. Cost Notes

The sizes chosen are the smallest sensible options, but **not all of this is guaranteed free**:

- **AWS** `t3.micro`: free-tier eligible for new accounts (750 hrs/month for 12 months); otherwise a few dollars/month. The Elastic IP is free **only while attached to a running instance** — AWS charges for idle EIPs.
- **Azure** `Standard_B1s`: free-tier eligible for new accounts for 12 months (and covered by the $200/30-day credit); otherwise ~$8–10/month. The Standard-SKU static public IP has a small hourly charge (~$3–4/month).
- **GCP** `e2-micro`: Always Free in `us-central1`, `us-west1`, or `us-east1` (one instance per account), and covered by the $300/90-day trial credit anyway; otherwise ~$6–7/month. A reserved static IP is free while attached, charged while idle.
- **OCI** `VM.Standard.E2.1.Micro`: **Always Free, permanently** (two instances per tenancy), as is `VM.Standard.A1.Flex` up to 4 OCPUs/24 GB total. One reserved public IP attached to a running instance is also within Always Free limits. OCI is the only cloud here where this whole stack stays free forever without a time limit — capacity permitting.

Rule of thumb: all four combined cost well under $1/day, and potentially $0 on fresh accounts. Still, **run `terraform destroy` when you're done experimenting** — forgotten lab resources are the classic surprise bill. Setting up billing alerts is worth five minutes: AWS **Budgets**, Azure **Cost Management → Budgets**, GCP **Billing → Budgets & alerts**, OCI **Billing & Cost Management → Budgets** — set a $5 or $10 threshold with an email alert on each.

---

## 19. Security Checklist

- [ ] Root/owner accounts protected with **MFA** on all four clouds (Step 1)
- [ ] Daily work done as an **IAM user / signed-in identity**, never AWS root
- [ ] Access keys, OCIDs, fingerprints, and secrets stored in a **password manager**, never in the repo
- [ ] OCI API private key kept in `~/.oci/` with `chmod 600`, **outside** the project folder
- [ ] `allowed_cidr` set to your IP (`x.x.x.x/32`), not `0.0.0.0/0`, for anything beyond a short-lived lab
- [ ] `terraform.tfvars` and `*.tfstate` confirmed absent from `git status` before every commit
- [ ] AWS `.pem` file stored outside the repo with `chmod 400` permissions
- [ ] Cloud credentials never hard-coded in `.tf` files — always CLI auth, env vars, tfvars, or CI secrets
- [ ] CI secrets stored as GitHub **repository secrets**, never in the workflow file itself
- [ ] Billing alerts configured on all four clouds
- [ ] Resources destroyed when the lab is finished

---

## 20. Next Steps and Improvements

Once the basics work, natural extensions of this project include:

**Remote state.** Local `terraform.tfstate` doesn't work for teams or CI. Move it to an S3 bucket (with DynamoDB locking), Azure Storage, a GCS bucket, or OCI Object Storage (which speaks the S3 protocol) by uncommenting and configuring the `backend` block in `main.tf`, then running `terraform init -migrate-state`.

**Modules.** Refactor each cloud's resources into a reusable module (`modules/aws-web/`, etc.) with its own variables and outputs, so you can stamp out multiple environments (dev/staging/prod) from the same code.

**HTTPS for real.** Port 443 is open, but Apache is only serving HTTP. Add a DNS record pointing at each IP and use Certbot/Let's Encrypt in the startup script — or put a cloud load balancer with a managed certificate in front (OCI's Always Free tier even includes a 10 Mbps load balancer).

**Workspaces or per-environment tfvars.** `terraform workspace new staging` plus `-var-file=staging.tfvars` gives you parallel environments without copying code.

**Policy and scanning.** Add `tflint` and `tfsec`/`checkov` steps to the CI workflow to catch misconfigurations (like `0.0.0.0/0` on port 22) automatically.

**Configuration management.** For anything more complex than one package, replace the bash startup script with cloud-init YAML, Ansible, or bake a custom image with Packer.
