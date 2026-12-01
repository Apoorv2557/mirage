# {{COMPANY}} Disaster Recovery Runbook
# Confidential — Systems Engineering Team

1. Primary database recovery:
   Host: {{HOST}}
   Bucket: s3://backups.{{DOMAIN}}/restore
   Decryption key: {{TOKEN}}

2. Failover procedure:
   Point DNS for {{DOMAIN}} to standby host: replica.{{DOMAIN}}
   Validate with token: {{TOKEN}}-DR
