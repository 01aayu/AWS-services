#!/bin/bash
sleep 3
curl -fsS http://localhost | grep -q "This text does not exist"
