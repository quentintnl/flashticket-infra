output "vpc_id" {
  value = aws_vpc.main.id
}

output "subnet_ids" {
  description = "Identifiants des sous-réseaux, par niveau et par zone"
  value       = { for k, s in aws_subnet.this : k => s.id }
}

output "subnet_cidrs" {
  value = { for k, s in aws_subnet.this : k => "${s.cidr_block} (${s.availability_zone})" }
}

output "security_group_ids" {
  value = {
    public = aws_security_group.public.id
    app    = aws_security_group.app.id
    data   = aws_security_group.data.id
  }
}
