output "instance_id" {
  description = "ID of the Clothing Store EC2 instance"
  value       = aws_instance.clothing_store.id
}

output "public_ip" {
  description = "Public IPv4 address of the EC2 instance"
  value       = aws_instance.clothing_store.public_ip
}

output "public_dns" {
  description = "Public DNS name of the EC2 instance"
  value       = aws_instance.clothing_store.public_dns
}

output "security_group_id" {
  description = "ID of the Clothing Store security group"
  value       = aws_security_group.clothing_store.id
}

output "ssh_command" {
  description = "Command for connecting to the Ubuntu EC2 instance"
  value       = "ssh -i ~/.ssh/clothing-store-ec2 ubuntu@${aws_instance.clothing_store.public_ip}"
}