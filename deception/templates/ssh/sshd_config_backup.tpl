# SSH Server Configuration Backup
# Host: {{HOST}}
Port 22
PermitRootLogin no
PasswordAuthentication no
AuthorizedKeysFile .ssh/authorized_keys
# Verification Canary: {{TOKEN}}
