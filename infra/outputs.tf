output "instance_public_ip" {
  description = "Public IPv4 address used by the Jenkins deployment stage."
  value       = aws_instance.app.public_ip
}
