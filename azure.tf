###############################################################################
# azure.tf — Azure: VNet, Route Table, Subnet, NSG, NIC, Static Public IP,
#            Ubuntu VM + Apache2
#
# Note: Azure VNets have built-in internet egress — there is no explicit
# Internet Gateway resource. The Standard static Public IP (Azure's
# equivalent of an Elastic IP) provides inbound reachability.
###############################################################################

resource "azurerm_resource_group" "main" {
  name     = "main-resources"
  location = var.azure_location
}

# 1. Create VPC (Virtual Network)
resource "azurerm_virtual_network" "main" {
  name                = "main-vnet"
  address_space       = ["10.1.0.0/16"]
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
}

# 3. Create Custom Route Table
resource "azurerm_route_table" "public" {
  name                = "public-rt"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name

  route {
    name           = "internet"
    address_prefix = "0.0.0.0/0"
    next_hop_type  = "Internet"
  }
}

# 4. Create a Subnet
resource "azurerm_subnet" "public" {
  name                 = "public-subnet"
  resource_group_name  = azurerm_resource_group.main.name
  virtual_network_name = azurerm_virtual_network.main.name
  address_prefixes     = ["10.1.1.0/24"]
}

# 5. Associate subnet with Route Table
resource "azurerm_subnet_route_table_association" "public" {
  subnet_id      = azurerm_subnet.public.id
  route_table_id = azurerm_route_table.public.id
}

# 6. Create Security Group (NSG) to allow ports 22, 80, 443
resource "azurerm_network_security_group" "allow_web" {
  name                = "allow-web-nsg"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name

  security_rule {
    name                       = "SSH"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = var.allowed_cidr == "0.0.0.0/0" ? "*" : var.allowed_cidr
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "HTTP"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = var.allowed_cidr == "0.0.0.0/0" ? "*" : var.allowed_cidr
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "HTTPS"
    priority                   = 120
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = var.allowed_cidr == "0.0.0.0/0" ? "*" : var.allowed_cidr
    destination_address_prefix = "*"
  }
}

# 8. Assign a static ("elastic") public IP — created first so the NIC can use it
resource "azurerm_public_ip" "web" {
  name                = "web-public-ip"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  allocation_method   = "Static"
  sku                 = "Standard"
}

# 7. Create a network interface with an IP in the subnet from step 4
resource "azurerm_network_interface" "web" {
  name                = "web-nic"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.public.id
    private_ip_address_allocation = "Static"
    private_ip_address            = "10.1.1.50"
    public_ip_address_id          = azurerm_public_ip.web.id
  }
}

# Attach the NSG to the NIC
resource "azurerm_network_interface_security_group_association" "web" {
  network_interface_id      = azurerm_network_interface.web.id
  network_security_group_id = azurerm_network_security_group.allow_web.id
}

# 9. Create Ubuntu server and install/enable Apache2
resource "azurerm_linux_virtual_machine" "web" {
  name                = "web-server-azure"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  size                = var.azure_vm_size
  admin_username      = var.azure_admin_username

  network_interface_ids = [azurerm_network_interface.web.id]

  admin_ssh_key {
    username   = var.azure_admin_username
    public_key = file(var.ssh_public_key_path)
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "0001-com-ubuntu-server-jammy"
    sku       = "22_04-lts-gen2"
    version   = "latest"
  }

  custom_data = base64encode(file("${path.module}/scripts/install_apache.sh"))
}
