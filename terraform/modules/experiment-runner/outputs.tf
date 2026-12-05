output "instance_id" {
  description = "ID usado para abrir a sessão no Session Manager"
  value       = aws_instance.runner.id
}

output "private_ip" {
  value = aws_instance.runner.private_ip
}