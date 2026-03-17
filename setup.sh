#!/bin/bash
set -e

echo "============================================"
echo "  Docker DevSecOps Challenge - Full Setup"
echo "============================================"

# ─────────────────────────────────────
# STEP 1 — Terraform
# ─────────────────────────────────────
echo ""
echo "STEP 1 — Provisioning EC2 instances with Terraform..."
cd terraform

# Clean old state if exists
rm -f docker-key.pem

terraform init
terraform apply -auto-approve

# Read outputs
NODE_A_DNS=$(terraform output -raw node_a_dns)
NODE_B_DNS=$(terraform output -raw node_b_dns)
NODE_A_IP=$(terraform output -raw node_a_private_ip)
NODE_B_IP=$(terraform output -raw node_b_private_ip)
NODE_A_HOSTNAME="ip-$(echo $NODE_A_IP | tr '.' '-')"
NODE_B_HOSTNAME="ip-$(echo $NODE_B_IP | tr '.' '-')"

echo ""
echo "Node A DNS:        $NODE_A_DNS"
echo "Node B DNS:        $NODE_B_DNS"
echo "Node A Private IP: $NODE_A_IP"
echo "Node B Private IP: $NODE_B_IP"
echo "Node A Hostname:   $NODE_A_HOSTNAME"
echo "Node B Hostname:   $NODE_B_HOSTNAME"

# ─────────────────────────────────────
# STEP 2 — Update Ansible playbooks
# ─────────────────────────────────────
echo ""
echo "STEP 2 — Updating Ansible playbooks with correct IPs..."
cd ../ansible

sed -i "s/node_a_dns:.*/node_a_dns: \"$NODE_A_DNS\"/" generate-certs.yml
sed -i "s/node_b_dns:.*/node_b_dns: \"$NODE_B_DNS\"/" generate-certs.yml
sed -i "s/node_a_ip:.*/node_a_ip: \"$NODE_A_IP\"/" generate-certs.yml

sed -i "s/node_a_private_ip: \"PLACEHOLDER\"/node_a_private_ip: \"$NODE_A_IP\"/g" install-consul.yml
sed -i "s/node_b_private_ip: \"PLACEHOLDER\"/node_b_private_ip: \"$NODE_B_IP\"/g" install-consul.yml

# Update docker-compose.yml
sed -i "s/PLACEHOLDER_NODE_A/$NODE_A_HOSTNAME/g" ../docker/docker-compose.yml
sed -i "s/PLACEHOLDER_NODE_B/$NODE_B_HOSTNAME/g" ../docker/docker-compose.yml

# ─────────────────────────────────────
# STEP 3 — Wait for EC2 to be ready
# ─────────────────────────────────────
echo ""
echo "STEP 3 — Waiting 30 seconds for EC2 instances to be ready..."
sleep 30

# ─────────────────────────────────────
# STEP 4 — Install Docker
# ─────────────────────────────────────
echo ""
echo "STEP 4 — Installing Docker on both nodes..."
ansible-playbook -i inventory.ini install-docker.yml

# ─────────────────────────────────────
# STEP 5 — Generate TLS Certificates
# ─────────────────────────────────────
echo ""
echo "STEP 5 — Generating TLS certificates..."

# Clean old certs
rm -f ../certs/*.pem ../certs/*.csr ../certs/*.cnf ../certs/*.srl

ansible-playbook generate-certs.yml

# ─────────────────────────────────────
# STEP 6 — Configure Docker TLS
# ─────────────────────────────────────
echo ""
echo "STEP 6 — Configuring Docker daemon with TLS..."
ansible-playbook -i inventory.ini configure-tls.yml

# ─────────────────────────────────────
# STEP 7 — Security Hardening
# ─────────────────────────────────────
echo ""
echo "STEP 7 — Applying security hardening..."
ansible-playbook -i inventory.ini security.yml

# ─────────────────────────────────────
# STEP 8 — Install Consul
# ─────────────────────────────────────
echo ""
echo "STEP 8 — Installing and configuring Consul..."
ansible-playbook -i inventory.ini install-consul.yml

# ─────────────────────────────────────
# STEP 9 — Set up Docker Swarm
# ─────────────────────────────────────
echo ""
echo "STEP 9 — Setting up Docker Swarm..."

# Init swarm on Node A
ssh -i ../terraform/docker-key.pem \
  -o StrictHostKeyChecking=no \
  ubuntu@$NODE_A_DNS \
  "docker swarm init --advertise-addr $NODE_A_IP || true"

# Get worker token separately
SWARM_TOKEN=$(ssh -i ../terraform/docker-key.pem \
  -o StrictHostKeyChecking=no \
  ubuntu@$NODE_A_DNS \
  "docker swarm join-token worker -q")

# Verify swarm
ssh -i ../terraform/docker-key.pem \
  -o StrictHostKeyChecking=no \
  ubuntu@$NODE_A_DNS \
  "docker node ls"

# ─────────────────────────────────────
# STEP 10 — Create overlay network and deploy containers
# ─────────────────────────────────────
echo ""
echo "STEP 10 — Creating overlay network and deploying containers..."

ssh -i ../terraform/docker-key.pem \
  -o StrictHostKeyChecking=no \
  ubuntu@$NODE_A_DNS << EOF

# Create overlay network
docker network create --driver overlay --attachable myoverlay 2>/dev/null || true

# Deploy nginx on Node A
docker service create \
  --name nginx \
  --network myoverlay \
  --constraint 'node.hostname==$NODE_A_HOSTNAME' \
  --publish 80:80 \
  nginx 2>/dev/null || true

# Deploy testapp on Node B
docker service create \
  --name testapp \
  --network myoverlay \
  --constraint 'node.hostname==$NODE_B_HOSTNAME' \
  alpine sleep infinity 2>/dev/null || true

# Wait for services to start
sleep 15

# Verify services
docker service ls
EOF

# ─────────────────────────────────────
# STEP 11 — Register nginx with Consul
# ─────────────────────────────────────
echo ""
echo "STEP 11 — Registering nginx with Consul..."
sleep 10

ssh -i ../terraform/docker-key.pem \
  -o StrictHostKeyChecking=no \
  ubuntu@$NODE_A_DNS << 'EOF'

# Get nginx overlay IP
NGINX_IP=$(docker inspect $(docker ps -q --filter name=nginx) \
  --format '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' \
  | tr ' ' '\n' | grep "^10.0.1" | head -1)

echo "nginx overlay IP: $NGINX_IP"

# Register with Consul
curl -X PUT http://localhost:8500/v1/agent/service/register \
  -H "Content-Type: application/json" \
  -d "{
    \"name\": \"nginx\",
    \"address\": \"$NGINX_IP\",
    \"port\": 80
  }"

echo "nginx registered with Consul!"

# Verify DNS
dig @127.0.0.1 -p 53 nginx.service.consul
EOF

# ─────────────────────────────────────
# STEP 12 — Fix DNS in testapp container
# ─────────────────────────────────────
echo ""
echo "STEP 12 — Fixing DNS in testapp container..."
sleep 5

ssh -i ../terraform/docker-key.pem \
  -o StrictHostKeyChecking=no \
  ubuntu@$NODE_B_DNS << 'EOF'

CONTAINER_ID=$(docker ps -q --filter name=testapp)

docker exec $CONTAINER_ID sh -c \
  "echo 'nameserver 172.18.0.1' > /etc/resolv.conf && \
   echo 'nameserver 8.8.8.8' >> /etc/resolv.conf && \
   echo 'search service.consul' >> /etc/resolv.conf"

echo "DNS fixed in testapp container!"
echo "Testing nginx.service.consul..."

docker exec $CONTAINER_ID sh -c "apk add curl -q && curl -s http://nginx.service.consul | grep title"
EOF

echo ""
echo "============================================"
echo "  Setup Complete!"
echo "============================================"
echo ""
echo "Node A DNS: $NODE_A_DNS"
echo "Node B DNS: $NODE_B_DNS"
echo ""
echo "Consul UI: http://$NODE_A_DNS:8500"
echo ""
echo "Test TLS:"
echo "docker --tlsverify \\"
echo "  --tlscacert=certs/ca.pem \\"
echo "  --tlscert=certs/cert.pem \\"
echo "  --tlskey=certs/key.pem \\"
echo "  --host=tcp://$NODE_A_DNS:2376 info"
