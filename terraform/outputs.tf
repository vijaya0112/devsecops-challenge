output "node_a_dns" {
  value       = aws_instance.node_a.public_dns
  description = "Public DNS of Node A"
}

output "node_b_dns" {
  value       = aws_instance.node_b.public_dns
  description = "Public DNS of Node B"
}

output "node_a_private_ip" {
  value       = aws_instance.node_a.private_ip
  description = "Private IP of Node A"
}

output "node_b_private_ip" {
  value       = aws_instance.node_b.private_ip
  description = "Private IP of Node B"
}
