# Crontab backup for {{USER}} on {{HOST}}
0 2 * * * /opt/scripts/backup.sh --token {{TOKEN}} --dest /var/backups
*/15 * * * * /opt/scripts/sync_data.sh --auth-bearer {{TOKEN}}-SYNC
