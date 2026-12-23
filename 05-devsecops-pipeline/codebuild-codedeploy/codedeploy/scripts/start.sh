#!/bin/bash
set -euo pipefail
IMAGE=$(cat /opt/codedeploy-lab/image_uri.txt)
aws ecr get-login-password --region us-east-2 | docker login --username AWS --password-stdin "${IMAGE%%/*}"
docker pull "$IMAGE"
docker rm -f web 2>/dev/null || true
docker run -d --name web --restart unless-stopped -p 80:80 "$IMAGE"
