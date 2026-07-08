###############################################################################
# variables.tf — Input variables for all three clouds
###############################################################################

# ----------------------------- Shared ---------------------------------------

variable "allowed_cidr" {
  description = "CIDR allowed to reach ports 22/80/443. Lock this down to your own IP (e.g. 1.2.3.4/32) for anything beyond a lab."
  type        = string
  default     = "0.0.0.0/0"
}

variable "ssh_public_key_path" {
  description = "Path to your SSH public key (used for Azure and GCP VMs)"
  type        = string
  default     = "~/.ssh/id_rsa.pub"
}

# ------------------------------ AWS -----------------------------------------

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "aws_key_name" {
  description = "Name of an existing AWS EC2 key pair for SSH"
  type        = string
}

variable "aws_instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t3.micro"
}

# ----------------------------- Azure ----------------------------------------

variable "azure_subscription_id" {
  description = "Azure subscription ID"
  type        = string
}

variable "azure_location" {
  description = "Azure region"
  type        = string
  default     = "East US"
}

variable "azure_vm_size" {
  description = "Azure VM size"
  type        = string
  default     = "Standard_B1s"
}

variable "azure_admin_username" {
  description = "Admin username for the Azure VM"
  type        = string
  default     = "azureuser"
}

# ------------------------------ GCP -----------------------------------------

variable "gcp_project_id" {
  description = "GCP project ID"
  type        = string
}

variable "gcp_region" {
  description = "GCP region"
  type        = string
  default     = "us-central1"
}

variable "gcp_zone" {
  description = "GCP zone"
  type        = string
  default     = "us-central1-a"
}

variable "gcp_machine_type" {
  description = "GCP machine type"
  type        = string
  default     = "e2-micro"
}
