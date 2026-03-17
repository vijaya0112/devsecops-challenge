variable "aws_region" {
  description = "AWS region to deploy resources"
  default     = "us-east-1"
}

variable "instance_type" {
  description = "EC2 instance type"
  default     = "t3.micro"
}

variable "ami_id" {
  description = "Ubuntu 22.04 AMI ID for us-east-1"
  default     = "ami-04680790a315cd58d"
}

variable "key_name" {
  description = "SSH key pair name"
  default     = "docker-key"
}
