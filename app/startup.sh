#! /bin/sh

touch /var/log/duc.log

# Regenerate the cron schedule from scratch on every start (truncate, do NOT
# append) so repeated container restarts can't pile up duplicate entries.
echo "Creating cron schedule: $SCHEDULE"
{
    echo "* * * * * root /manual_scan.sh"
    echo "$SCHEDULE root /scan.sh"
} > /etc/cron.d/duc-index
chmod 0644 /etc/cron.d/duc-index
cron

# Kick the initial scan off in the background so the web UI is available within
# seconds of a (re)create. It serves the persisted DB from the volume while this
# refresh runs; scan.sh's PID lock guards against overlap with scheduled scans.
echo "Starting initial recursive scan in background"
echo "Now: $(date)"
/scan.sh &

echo "Launching webserver"
/etc/init.d/fcgiwrap start
nginx
