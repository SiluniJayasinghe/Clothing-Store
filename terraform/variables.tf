variable "aws_region" {
  description = "AWS region for infrastructure deployment"
  type        = string
  default     = "ap-south-1"
}

variable "aws_profile" {
  description = "AWS CLI authentication profile"
  type        = string
  default     = "clothing-store"
}

variable "vpc_id" {
  description = "ID of the existing VPC"
  type        = string
}

variable "subnet_id" {
  description = "ID of the existing public subnet"
  type        = string
}

variable "ami_id" {
  description = "Official Ubuntu Server AMI ID"
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t3.small"
}

variable "root_volume_size" {
  description = "Root EBS volume size in GiB"
  type        = number
  default     = 20
}

variable "public_key_path" {
  description = "Path to the local SSH public key"
  type        = string
  default     = "~/.ssh/clothing-store-ec2.pub"
}

variable "ssh_allowed_cidr" {
  description = "Administrator public IPv4 address in CIDR notation"
  type        = string

  validation {
    condition = (
      can(cidrnetmask(var.ssh_allowed_cidr)) &&
      endswith(var.ssh_allowed_cidr, "/32")
    )
    error_message = "Provide a valid IPv4 address with a /32 prefix."
  }
}

variable "enable_public_web" {
  description = "Enable public HTTP and HTTPS access"
  type        = bool
  default     = false
}