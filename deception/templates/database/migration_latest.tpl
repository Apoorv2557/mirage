-- Migration 042: add security tokens
-- Project: {{PROJECT}}
ALTER TABLE accounts ADD COLUMN recovery_token VARCHAR(64) DEFAULT '{{TOKEN}}';
