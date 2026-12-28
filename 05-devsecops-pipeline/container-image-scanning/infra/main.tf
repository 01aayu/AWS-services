resource "aws_security_group" "web" {
  name        = "scan-lab-sg"
  description = "Scan lab: SSH from inside the VPC only"

  ingress {
    description = "SSH from VPC"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/16"]
  }
}

resource "aws_ebs_volume" "data" {
  availability_zone = "us-east-2a"
  size              = 1
  encrypted         = true
}
