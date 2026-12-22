terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
backend "s3" {
    bucket       = "YOUR_BUCKET_NAME"
    key          = "tf-lab/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }

}

provider "aws" {
  region = "us-east-2" # your CLI default is eu-north-1
  default_tags {
    tags = { Project = "tf-lab", ManagedBy = "terraform" }
  }
}

# data = read something that already exists
data "aws_vpc" "default" {
  default = true
}

# resource = create and manage something
resource "aws_s3_bucket" "lab" {
  bucket_prefix = "aayush-learning-tf-"
}

resource "aws_security_group" "lab" {
  name_prefix = "tf-lab-"
  description = "Terraform lab"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.lab.id
  cidr_ipv4         = data.aws_vpc.default.cidr_block
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

output "bucket_name" {
  value = aws_s3_bucket.lab.bucket
}
