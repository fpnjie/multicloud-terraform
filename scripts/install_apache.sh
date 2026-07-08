#!/bin/bash
set -e

apt-get update -y
apt-get install -y apache2
systemctl enable apache2
systemctl start apache2

echo "<h1>Hello from Ubuntu + Apache2 (deployed with Terraform)</h1><p>Host: $(hostname)</p>" > /var/www/html/index.html
