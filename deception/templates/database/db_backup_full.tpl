-- {{COMPANY}} Database Backup
-- Host: {{HOST}}
-- Database: {{PROJECT}}_production
-- Canary Token: {{TOKEN}}

CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    username VARCHAR(50),
    email VARCHAR(100),
    password_hash VARCHAR(128)
);

INSERT INTO users (username, email, password_hash) VALUES
('{{USER}}', '{{USER}}@{{DOMAIN}}', 'hash_{{TOKEN}}'),
('service_sync', 'sync@{{DOMAIN}}', 'token_{{TOKEN}}');
