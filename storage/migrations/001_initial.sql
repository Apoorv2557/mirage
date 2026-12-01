-- MIRAGE v2 SQLite Schema — Migration 001_initial.sql
-- Persistence mirror of the JSONL event logs.

CREATE TABLE IF NOT EXISTS schema_migrations (
    version VARCHAR(64) PRIMARY KEY,
    applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS sessions (
    session_id VARCHAR(64) PRIMARY KEY,
    arm VARCHAR(32) DEFAULT 'adaptive',
    status VARCHAR(32) DEFAULT 'active',
    created_at TIMESTAMP,
    ended_at TIMESTAMP,
    risk_score INTEGER DEFAULT 0,
    primary_interest VARCHAR(64)
);

CREATE TABLE IF NOT EXISTS events (
    event_id VARCHAR(32) PRIMARY KEY,
    seq INTEGER NOT NULL,
    session_id VARCHAR(64) NOT NULL,
    timestamp TIMESTAMP NOT NULL,
    event_type VARCHAR(64) NOT NULL,
    source VARCHAR(64) NOT NULL,
    category VARCHAR(64),
    stage VARCHAR(64),
    resource TEXT,
    command TEXT,
    dir TEXT,
    pid INTEGER,
    user VARCHAR(64),
    decoy_id VARCHAR(32),
    canary_id VARCHAR(64),
    FOREIGN KEY(session_id) REFERENCES sessions(session_id)
);

CREATE INDEX IF NOT EXISTS idx_events_session_seq ON events(session_id, seq);
CREATE INDEX IF NOT EXISTS idx_events_category ON events(category);

CREATE TABLE IF NOT EXISTS snapshots (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id VARCHAR(64) NOT NULL,
    timestamp TIMESTAMP NOT NULL,
    event_count INTEGER NOT NULL,
    risk_score INTEGER NOT NULL,
    risk_level VARCHAR(32) NOT NULL,
    top_category VARCHAR(64),
    interest_json TEXT,
    recent_json TEXT,
    stages_json TEXT,
    FOREIGN KEY(session_id) REFERENCES sessions(session_id)
);

CREATE INDEX IF NOT EXISTS idx_snapshots_session ON snapshots(session_id);

CREATE TABLE IF NOT EXISTS decoys (
    decoy_id VARCHAR(32) PRIMARY KEY,
    session_id VARCHAR(64) NOT NULL,
    category VARCHAR(64) NOT NULL,
    path TEXT NOT NULL,
    token VARCHAR(64) NOT NULL,
    created_at TIMESTAMP NOT NULL,
    accessed_count INTEGER DEFAULT 0,
    FOREIGN KEY(session_id) REFERENCES sessions(session_id)
);

CREATE INDEX IF NOT EXISTS idx_decoys_session ON decoys(session_id);
CREATE INDEX IF NOT EXISTS idx_decoys_token ON decoys(token);

CREATE TABLE IF NOT EXISTS adaptations (
    decision_id VARCHAR(64) PRIMARY KEY,
    session_id VARCHAR(64) NOT NULL,
    timestamp TIMESTAMP NOT NULL,
    level VARCHAR(16) NOT NULL,
    category VARCHAR(64) NOT NULL,
    trigger TEXT NOT NULL,
    count INTEGER NOT NULL,
    status VARCHAR(32) NOT NULL,
    reason TEXT,
    destination TEXT,
    FOREIGN KEY(session_id) REFERENCES sessions(session_id)
);

CREATE INDEX IF NOT EXISTS idx_adaptations_session ON adaptations(session_id);

CREATE TABLE IF NOT EXISTS experiment_runs (
    run_id VARCHAR(64) PRIMARY KEY,
    arm VARCHAR(32) NOT NULL,
    persona VARCHAR(64) NOT NULL,
    seed INTEGER NOT NULL,
    session_id VARCHAR(64),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    unique_resources INTEGER DEFAULT 0,
    stages_reached INTEGER DEFAULT 0,
    decoys_exposed INTEGER DEFAULT 0,
    hit_rate REAL DEFAULT 0.0
);
