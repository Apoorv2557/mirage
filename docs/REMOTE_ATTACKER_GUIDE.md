# MIRAGE v3: Teammate Remote Attacker & Testing Guide

This guide provides instructions for connecting to the MIRAGE v3 Remote Cyber-Deception Gateway (RDG) from a teammate's computer on the same local network (LAN) or virtual private network.

---

## 1. Prerequisites

- SSH client installed on your computer (`OpenSSH` on Linux, macOS, or Windows WSL / PowerShell).
- Network access to the MIRAGE host machine on port **2222**.

To verify network reachability:
```bash
ping <MIRAGE_HOST_IP>
```

---

## 2. Demonstration Accounts & Credentials

The gateway is pre-configured with 4 disposable demonstration accounts representing standard corporate personas:

| Username | Role | Demonstration Password | Notes |
| :--- | :--- | :--- | :--- |
| `admin` | System Administrator | `PinnacleAdmin2026!` | Highest curiosity profile; synthetic `sudo -l` access |
| `jmartin` | Lead DevOps Engineer | `Summer2026Atlas!` | Access to deployment scripts & backup keys |
| `developer` | Backend Engineer | `DevAccess#2026` | Access to database schemas & environment configs |
| `guest` | Temporary Contractor | `Demo1234!` | Restricted contractor view |

> **Security Note:** All passwords are evaluated against salted SHA-256 hashes. Passwords typed by attackers are never stored in plaintext. Failed attempts are rate-limited to 5 per 60 seconds per IP.

---

## 3. Connecting to the Gateway

Connect using standard SSH on port `2222`:

```bash
ssh admin@<MIRAGE_HOST_IP> -p 2222
```

*(If testing locally on the same host, replace `<MIRAGE_HOST_IP>` with `127.0.0.1`)*

When prompted:
```
admin@<MIRAGE_HOST_IP>'s password: Admin@Mirage2026!
```

Upon successful authentication, you will be greeted with the simulated corporate terminal banner:
```
======================================================================
  Pinnacle Energy Systems — Corporate Operations Gateway (Internal)   
  Authorized Access Only. All connections are monitored and logged.    
======================================================================
admin@pinnacle-gw01:~$
```

---

## 4. Exploring the Synthetic Environment

The session is hosted entirely inside an in-memory virtual filesystem. Try executing standard attacker reconnaissance commands:

### Basic Reconnaissance
```bash
whoami
id
pwd
uname -a
ls -la
```

### File Inspection
```bash
cat notes.txt
cat /Credentials/api_keys.env
cat /Database/schema.sql
cat /Backups/db_backup_2026.tar.gz
```

### Privilege Escalation Probing
```bash
sudo -l
cat /var/log/auth.log
```

### Path Traversal Defense Verification
Try attempting to access real host files:
```bash
cat /etc/passwd
cat ../../etc/shadow
ls /root
```
*Observe that the synthetic containment engine securely blocks traversal and returns virtual "File not found" or empty results, ensuring 100% host isolation.*

---

## 5. Dynamic Adaptive Deception & Canaries

- **Tripwire Canary Tokens:** Reading `/Credentials/api_keys.env` or `/home/admin/Documents/confidential_aws.env` will trip real-time canary alerts on the dashboard.
- **Dynamic Decoy Injection:** As you browse database files or server backups, MIRAGE automatically injects new context-sensitive decoy files into your virtual directory. Try running `ls -la` in `/Database` after reading `schema.sql` to observe dynamically spawned decoys!

---

## 6. Disconnecting

To end your session cleanly:
```bash
exit
```

---

## 7. Troubleshooting

- **Connection refused on port 2222:**  
  Verify that the gateway daemon is running:
  ```bash
  ./bin/mirage gateway status
  ./bin/mirage gateway start
  ```
- **Host key warning:**  
  Because the gateway generates an ephemeral RSA host key for security, you can connect without saving host keys using:
  ```bash
  ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no admin@<IP> -p 2222
  ```
- **Account locked out:**  
  If you exceed 5 failed login attempts in 60 seconds, the IP rate-limiter will temporarily reject connections. Wait 3 minutes or restart the gateway:
  ```bash
  ./bin/mirage gateway restart
  ```
