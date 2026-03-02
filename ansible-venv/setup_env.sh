#!/bin/bash
sudo apt install python3-venv -y
echo "Creating Python Virtual Environment..."
python3 -m venv ansible
source ansible/bin/activate
echo "Installing Python Dependencies..."
pip install --upgrade pip
pip install -r requirements.txt
echo "Installing Ansible Collections..."
ansible-galaxy collection install community.general kubernetes.core
echo "Installing vSphere SDK..."
pip install --upgrade git+https://github.com/vmware/vsphere-automation-sdk-python.git
echo "Setup Complete. Run 'source ansible/bin/activate' to start."
