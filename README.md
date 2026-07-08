# Multi-Cloud Terraform: Ubuntu + Apache2 on AWS, Azure & GCP

Terraform configuration that provisions the same web-server stack on three clouds:

1. VPC / Virtual Network
2. Internet Gateway (explicit on AWS; built-in on Azure/GCP)
3. Custom Route Table
4. Subnet
5. Subnet ↔ Route Table association
6. Security Group / NSG / Firewall allowing ports **22, 80, 443**
7. Network interface with a fixed private IP in the subnet
8. Elastic / Static public IP attached to that interface
9. Ubuntu 22.04 server with **Apache2** installed and enabled

## Repository layout

```
.
├── main.tf                      # Terraform settings + provider config
├── aws.tf                       # AWS resources
├── azure.tf                     # Azure resources
├── gcp.tf                       # GCP resources
├── variables.tf                 # Input variables
├── outputs.tf                   # Public IPs + SSH commands
├── terraform.tfvars.example     # Copy to terraform.tfvars and fill in
├── scripts/
│   └── install_apache.sh        # Shared startup script (all 3 clouds)
└── .github/workflows/
    └── terraform.yml            # CI: fmt + validate on push/PR
```

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/downloads) >= 1.5
- Credentials configured for each cloud you intend to deploy to:
  - **AWS**: `aws configure` (or `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` env vars), plus an existing EC2 key pair
  - **Azure**: `az login`
  - **GCP**: `gcloud auth application-default login`
- An SSH public key (default path `~/.ssh/id_rsa.pub`) for the Azure and GCP VMs

## Usage

```bash
# 1. Configure your values
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars

# 2. Initialize
terraform init

# 3. Review the plan
terraform plan

# 4. Deploy
terraform apply
```

When apply finishes, Terraform prints the public IP and an SSH command for each cloud. Open any of the IPs in a browser to see the Apache welcome page.

### Deploying only one cloud

All three providers must be able to authenticate for a full apply. To deploy a single cloud, use targets:

```bash
terraform apply -target=aws_instance.web        # AWS only (pulls in dependencies)
terraform apply -target=azurerm_linux_virtual_machine.web
terraform apply -target=google_compute_instance.web
```

### Tearing down

```bash
terraform destroy
```

## Cloud-specific notes

| Concept | AWS | Azure | GCP |
|---|---|---|---|
| VPC | `aws_vpc` | `azurerm_virtual_network` | `google_compute_network` |
| Internet Gateway | `aws_internet_gateway` | Built into VNet | Implicit (`default-internet-gateway`) |
| Route table | `aws_route_table` + association | `azurerm_route_table` + association | `google_compute_route` (network-wide) |
| Security | `aws_security_group` | `azurerm_network_security_group` | `google_compute_firewall` |
| Standalone NIC | `aws_network_interface` | `azurerm_network_interface` | Defined inside the instance |
| Elastic IP | `aws_eip` | `azurerm_public_ip` (Static) | `google_compute_address` |

Private IPs used: AWS `10.0.1.50`, Azure `10.1.1.50`, GCP `10.2.1.50`.

## Security

- `allowed_cidr` defaults to `0.0.0.0/0` (open to the world) for lab convenience. **Set it to your own IP (`x.x.x.x/32`) for anything real.**
- `terraform.tfvars` and all state files are gitignored — never commit them. State contains sensitive values.
- For team use, configure a remote backend (see the commented block in `main.tf`) instead of local state.

## CI

The included GitHub Actions workflow runs `terraform fmt -check` and `terraform validate` on every push and pull request to `main`. A commented-out `plan` job is included — enable it after adding cloud credentials as repository secrets.
