-- Schema Export for {{PROJECT}}
-- Canary identifier: {{TOKEN}}
CREATE TABLE api_credentials (
    key_id VARCHAR(64) PRIMARY KEY,
    secret_value VARCHAR(128) NOT NULL DEFAULT '{{TOKEN}}'
);
