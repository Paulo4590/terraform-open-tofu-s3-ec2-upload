terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# S3 bucket
resource "aws_s3_bucket" "app_bucket" {
  bucket        = var.bucket_name
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "block" {
  bucket                  = aws_s3_bucket.app_bucket.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# IAM Role for EC2 to access S3
data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ec2_role" {
  name               = "${var.project_name}-ec2-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json
}

data "aws_iam_policy_document" "s3_policy" {
  statement {
    actions = ["s3:PutObject", "s3:GetObject", "s3:ListBucket"]
    resources = [
      aws_s3_bucket.app_bucket.arn,
      "${aws_s3_bucket.app_bucket.arn}/*"
    ]
  }
}

resource "aws_iam_policy" "s3_policy" {
  name   = "${var.project_name}-s3-policy"
  policy = data.aws_iam_policy_document.s3_policy.json
}

resource "aws_iam_role_policy_attachment" "attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = aws_iam_policy.s3_policy.arn
}

resource "aws_iam_instance_profile" "ec2_profile" {
  name = "${var.project_name}-instance-profile"
  role = aws_iam_role.ec2_role.name
}

# Default VPC (si tu cuenta no tiene VPC por defecto, te paso variante luego)
data "aws_vpc" "default" {
  default = true
}

# SG HTTP
resource "aws_security_group" "web_sg" {
  name   = "${var.project_name}-sg"
  vpc_id = data.aws_vpc.default.id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.allowed_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# Amazon Linux 2023 AMI (x86_64)
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["137112412989"] # Amazon
  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }
}

# EC2 instance with Flask uploader
resource "aws_instance" "web" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = "t2.micro"
  iam_instance_profile   = aws_iam_instance_profile.ec2_profile.name
  vpc_security_group_ids = [aws_security_group.web_sg.id]

  # Heredoc SIN comillas para interpolar var.bucket_name en el unit file
  user_data = <<UD
#!/bin/bash
set -eux
dnf update -y
dnf install -y python3-pip
pip3 install flask boto3

mkdir -p /opt/uagapp
cat >/opt/uagapp/app.py << 'PYEOF'
from flask import Flask, request, render_template_string
import boto3, os
BUCKET=os.environ.get("BUCKET_NAME","")
app=Flask(__name__)
HTML="""<!doctype html><title>Subir foto a S3</title><h1>Sube una imagen</h1>
<form method=post enctype=multipart/form-data>
<input type=file name=file><input type=submit value=Subir></form><p>{{msg}}</p>"""
@app.route("/", methods=["GET","POST"])
def up():
    msg=""
    if request.method=="POST":
        f=request.files.get("file")
        if f and BUCKET:
            boto3.client("s3").upload_fileobj(f, BUCKET, f.filename,
                                              ExtraArgs={"ContentType": f.content_type})
            msg=f"Subido como s3://{BUCKET}/{f.filename}"
        else:
            msg="No file o BUCKET no configurado"
    return render_template_string(HTML, msg=msg)
if __name__=="__main__": app.run(host="0.0.0.0", port=80)
PYEOF

cat >/etc/systemd/system/uagapp.service << SYSEOF
[Unit]
Description=UAG Upload App
After=network.target
[Service]
Environment=BUCKET_NAME=${var.bucket_name}
ExecStart=/usr/bin/python3 /opt/uagapp/app.py
Restart=always
User=root
[Install]
WantedBy=multi-user.target
SYSEOF

systemctl daemon-reload
systemctl enable uagapp
systemctl start uagapp
UD

  tags = { Name = "${var.project_name}-web" }
}
