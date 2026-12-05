output "cluster_endpoint" {
  description = "Endpoint de escrita do cluster"
  value       = aws_rds_cluster.main.endpoint
}

output "cluster_port" {
  value = aws_rds_cluster.main.port
}

output "database_name" {
  value = aws_rds_cluster.main.database_name
}

output "security_group_id" {
  value = aws_security_group.aurora.id
}