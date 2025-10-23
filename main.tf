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

# S3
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

# VPC por defecto
data "aws_vpc" "default" { default = true }

# SG HTTP
resource "aws_security_group" "web_sg" {
  name   = "${var.project_name}-sg"
  vpc_id = data.aws_vpc.default.id
  ingress { from_port=80 to_port=80 protocol="tcp" cidr_blocks=[var.allowed_cidr] }
  egress  { from_port=0  to_port=0  protocol="-1"  cidr_blocks=["0.0.0.0/0"] }
}

# AMI Amazon Linux 2023 (x86_64)
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["137112412989"]
  filter { name = "name" values = ["al2023-ami-*-x86_64"] }
}

# EC2 SIN instance profile (no rol)
resource "aws_instance" "web" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = "t2.micro"
  vpc_security_group_ids = [aws_security_group.web_sg.id]

  user_data = <<UD
#!/bin/bash
set -eux
dnf update -y
dnf install -y python3-pip
pip3 install flask
mkdir -p /opt/uagapp
cat >/opt/uagapp/app.py << 'PY'
from flask import Flask, request, render_template_string
import os
SAVE="/opt/uagapp/uploads"; os.makedirs(SAVE, exist_ok=True)
app=Flask(__name__)
HTML="""<!doctype html><title>Subir foto (simulación S3)</title><h1>Sube una imagen</h1>
<form method=post enctype=multipart/form-data>
<input type=file name=file><input type=submit value=Subir></form><p>{{msg}}</p>"""
@app.route("/", methods=["GET","POST"])
def up():
    msg=""
    if request.method=="POST":
        f=request.files.get("file")
        if f:
            path=os.path.join(SAVE, f.filename); f.save(path)
            msg=f"Guardado localmente en {path} (sin rol IAM, no se sube a S3)"
        else:
            msg="No file recibido"
    return render_template_string(HTML, msg=msg)
if __name__=="__main__": app.run(host="0.0.0.0", port=80)
PY
cat >/etc/systemd/system/uagapp.service << 'SY'
[Unit]
Description=UAG Upload App (Local save)
After=network.target
[Service]
ExecStart=/usr/bin/python3 /opt/uagapp/app.py
Restart=always
User=root
[Install]
WantedBy=multi-user.target
SY
systemctl daemon-reload && systemctl enable uagapp && systemctl start uagapp
UD

  tags = { Name = "${var.project_name}-web" }
}

output "bucket_name"   { value = aws_s3_bucket.app_bucket.bucket }
output "ec2_public_ip" { value = aws_instance.web.public_ip }
output "upload_url"    { value = "http://${aws_instance.web.public_ip}/" }
