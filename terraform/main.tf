# Register the existing SSH public key
resource "aws_key_pair" "clothing_store" {
  key_name   = "clothing-store-ec2"
  public_key = file(pathexpand(var.public_key_path))
}

# Create a dedicated security group
resource "aws_security_group" "clothing_store" {
  name        = "clothing-store-sg"
  description = "Security group for Clothing Store EC2"
  vpc_id      = var.vpc_id

  tags = {
    Name = "clothing-store-sg"
  }
}

# Allow SSH only from the administrator's public IP
resource "aws_vpc_security_group_ingress_rule" "ssh" {
  security_group_id = aws_security_group.clothing_store.id

  description = "Restricted administrator SSH access"
  cidr_ipv4   = var.ssh_allowed_cidr
  from_port   = 22
  to_port     = 22
  ip_protocol = "tcp"
}

# Allow public HTTP when explicitly enabled
resource "aws_vpc_security_group_ingress_rule" "http" {
  count = var.enable_public_web ? 1 : 0

  security_group_id = aws_security_group.clothing_store.id

  description = "Public HTTP access"
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 80
  to_port     = 80
  ip_protocol = "tcp"
}

# Allow public HTTPS when explicitly enabled
resource "aws_vpc_security_group_ingress_rule" "https" {
  count = var.enable_public_web ? 1 : 0

  security_group_id = aws_security_group.clothing_store.id

  description = "Public HTTPS access"
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 443
  to_port     = 443
  ip_protocol = "tcp"
}

# Allow outbound IPv4 traffic
resource "aws_vpc_security_group_egress_rule" "outbound" {
  security_group_id = aws_security_group.clothing_store.id

  description = "Allow outbound IPv4 traffic"
  cidr_ipv4   = "0.0.0.0/0"
  ip_protocol = "-1"
}

# Create the EC2 instance
resource "aws_instance" "clothing_store" {
  ami           = var.ami_id
  instance_type = var.instance_type
  subnet_id     = var.subnet_id

  key_name = aws_key_pair.clothing_store.key_name

  vpc_security_group_ids = [
    aws_security_group.clothing_store.id
  ]

  associate_public_ip_address = true
  monitoring                  = false

  credit_specification {
    cpu_credits = "standard"
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size
    encrypted             = true
    delete_on_termination = true
  }

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  tags = {
    Name = "clothing-store-ec2"
  }
}