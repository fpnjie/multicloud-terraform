#!/bin/bash
set -e

apt-get update -y
apt-get install -y apache2
systemctl enable apache2
systemctl start apache2

# OCI Ubuntu images ship with in-OS iptables rules that block 80/443.
# Open them if iptables is active; harmless no-op on AWS/Azure/GCP.
if command -v iptables >/dev/null 2>&1; then
  iptables -C INPUT -p tcp --dport 80 -j ACCEPT 2>/dev/null || iptables -I INPUT 5 -p tcp --dport 80 -j ACCEPT
  iptables -C INPUT -p tcp --dport 443 -j ACCEPT 2>/dev/null || iptables -I INPUT 6 -p tcp --dport 443 -j ACCEPT
  command -v netfilter-persistent >/dev/null 2>&1 && netfilter-persistent save || true
fi

echo "<h1>Hello from Ubuntu + Apache2 (deployed with Terraform)</h1><p>Host: $(hostname)</p>" > /var/www/html/index.html
