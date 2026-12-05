variable "aws_region" {
  description = "AWS region for ECR and EC2."
  type        = string
  default     = "ap-south-1"
}

variable "ec2_key_pair_name" {
  description = "Existing EC2 key pair in the selected region."
  type        = string
}

variable "ssh_allowed_cidr" {
  description = "Public IPv4 CIDR allowed to SSH to the EC2 instance, usually your Jenkins host IP with /32."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.ssh_allowed_cidr))
    error_message = "ssh_allowed_cidr must be a valid IPv4 CIDR, for example 203.0.113.10/32."
  }
}

variable "instance_type" {
  description = "EC2 instance type for the TaskFlow host."
  type        = string
  default     = "t3.micro"
}
