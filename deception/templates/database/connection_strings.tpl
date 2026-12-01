# {{COMPANY}} Database Connection Strings
# Project: {{PROJECT}}

DATABASE_URL=postgresql://{{USER}}:{{TOKEN}}@{{HOST}}:5432/{{PROJECT}}_production
REPLICA_URL=postgresql://read_only:{{TOKEN}}-ro@replica.{{DOMAIN}}:5432/{{PROJECT}}_production
REDIS_URL=redis://:{{TOKEN}}-redis@redis.{{DOMAIN}}:6379/0
