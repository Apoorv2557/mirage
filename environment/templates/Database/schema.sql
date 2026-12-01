-- Production Database Schema Export
-- Host: db-primary.corp.pinnacle-dynamics.example
-- Database: atlas_production

CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    username VARCHAR(50) NOT NULL,
    email VARCHAR(100) NOT NULL,
    password_hash VARCHAR(128) NOT NULL,
    canary_token VARCHAR(64) DEFAULT 'MIRAGE-seed-db-token01'
);

INSERT INTO users (username, email, password_hash) VALUES
('jmartin', 'jmartin@pinnacle-dynamics.example', 'hash_MIRAGE-seed-adminhash'),
('aturner', 'aturner@pinnacle-dynamics.example', 'hash_MIRAGE-seed-dbahash');
