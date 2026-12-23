#!/bin/bash
sleep 3
curl -fsS http://localhost | grep -q "Hello from CodeBuild"
