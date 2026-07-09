###############################################################################
# outputs.tf — Public IPs and connection info for each cloud
###############################################################################

output "aws_public_ip" {
  description = "Elastic IP of the AWS web server"
  value       = aws_eip.web.public_ip
}

output "aws_ssh_command" {
  description = "SSH command for the AWS server"
  value       = "ssh -i <your-key.pem> ubuntu@${aws_eip.web.public_ip}"
}

output "azure_public_ip" {
  description = "Static public IP of the Azure web server"
  value       = azurerm_public_ip.web.ip_address
}

output "azure_ssh_command" {
  description = "SSH command for the Azure server"
  value       = "ssh ${var.azure_admin_username}@${azurerm_public_ip.web.ip_address}"
}

output "gcp_public_ip" {
  description = "Static external IP of the GCP web server"
  value       = google_compute_address.web.address
}

output "gcp_ssh_command" {
  description = "SSH command for the GCP server"
  value       = "ssh ubuntu@${google_compute_address.web.address}"
}

output "oci_public_ip" {
  description = "Reserved public IP of the OCI web server"
  value       = oci_core_public_ip.web.ip_address
}

output "oci_ssh_command" {
  description = "SSH command for the OCI server"
  value       = "ssh ubuntu@${oci_core_public_ip.web.ip_address}"
}
