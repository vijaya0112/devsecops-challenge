[managers]
node-a ansible_host=${node_a_host} ansible_user=ubuntu ansible_ssh_private_key_file=${ssh_key_file} ansible_ssh_common_args='-o StrictHostKeyChecking=no'

[workers]
node-b ansible_host=${node_b_host} ansible_user=ubuntu ansible_ssh_private_key_file=${ssh_key_file} ansible_ssh_common_args='-o StrictHostKeyChecking=no'

[all:children]
managers
workers
