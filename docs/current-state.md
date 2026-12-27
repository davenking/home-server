# KingyPiNAS Current State

Last updated: 2026-12-27

## Platform Status

The Raspberry Pi 5 server has reached a stable operational baseline.

Storage is provided by a four-drive RAID 5 array mounted at `/srv`.

The platform provides automated media management, local and remote
media playback, system monitoring and archive extraction.

## Working Services

### Gluetun

- Proton VPN using WireGuard.
- Provides the VPN gateway for qBittorrent.
- Configuration: `/srv/docker-data/gluetun`

### qBittorrent

- Runs through the Gluetun network namespace.
- Web UI secured.
- Configuration: `/srv/docker-data/qbittorrent`
- Downloads: `/srv/media/torrents`

### Prowlarr

- Centralised indexer management.
- Web UI port: `9696`
- Configuration: `/srv/docker-data/prowlarr`
- Integrates with Sonarr and Radarr.

### Sonarr

- Automated TV series management.
- Web UI port: `8989`
- Configuration: `/srv/docker-data/sonarr`
- Media library: `/srv/media/tv`
- Integrates with Prowlarr and qBittorrent.

### Radarr

- Automated movie management.
- Web UI port: `7878`
- Configuration: `/srv/docker-data/radarr`
- Media library: `/srv/media/movies`
- Integrates with Prowlarr and qBittorrent.

### Jellyfin

- Local and remote media playback.
- Web UI port: `8096`
- Configuration: `/srv/docker-data/jellyfin`
- Libraries:
  - Movies
  - TV
  - Home Movies
  - Family AV
- Remote access provided through Cloudflare Tunnel.

### Cloudflared

- Authenticated Cloudflare Tunnel.
- Provides remote access without router port forwarding.

### Dashboard

- Custom KingyPiNAS monitoring dashboard.
- Served by an Nginx Docker container.
- Monitoring data collected by `scripts/collect-status.sh`.
- JSON status file: `dashboard/status.json`
- Collection scheduled using a systemd timer.

### Unpackerr

Added: 2026-12-27

- Automatically extracts archived downloads for Sonarr and Radarr.
- Configuration: `/srv/docker-data/unpackerr`
- Downloads: `/srv/media/torrents`
- Runs as UID/GID 1000:1000.
- Limited to one concurrent extraction.
- Retains original torrent archives.
- Cleans up extracted files five minutes after successful import.
- API credentials stored outside the Git repository.

Validation:

- Sonarr: eight archived episodes successfully extracted
  and imported, with zero failures or retries.
- Radarr: API connection confirmed; extraction test pending.

## Networking

- Ethernet only.
- Wi-Fi disabled.
- IP address: `192.168.1.217`
- DHCP reservation provided by BT Smart Hub 2.

Ethernet-only networking has significantly improved reliability.

Occasional SSH session disconnections have been observed without
corresponding interruptions to server operation.

## Docker Platform

Docker services are managed through:

`/srv/home-server/docker-compose.yml`

Application configuration and persistent data are stored separately
from the Git repository under `/srv/docker-data`.

qBittorrent shares Gluetun's network namespace using:

```yaml
network_mode: "service:gluetun"
```

Sonarr and Radarr communicate with qBittorrent through:

`http://gluetun:8080`

Unpackerr communicates directly with Sonarr and Radarr over the
internal Docker network.

## Media Automation Architecture

Download management:

```text
              Prowlarr
              /      \
          Sonarr     Radarr
              \      /
             qBittorrent
                  |
             Gluetun VPN
                  |
               Internet
```

Media processing:

```text
       Completed downloads
                |
                v
        Archive extraction
        (Unpackerr, if required)
                |
                v
         Sonarr / Radarr
          Import & rename
                |
                v
           Media library
                |
                v
             Jellyfin
                |
                v
        Local & remote users
```

## Monitoring

The dashboard monitors:

- Server uptime.
- CPU temperature.
- Individual drive temperatures.
- RAID health.
- RAID and SD card storage utilisation.
- RAM utilisation.
- Docker service status and uptime.
- VPN health.
- qBittorrent connection status.
- qBittorrent DHT node count.

Monitoring continues independently of the recovery script.

## qBittorrent Connectivity Recovery

A VPN reconnection can occasionally leave qBittorrent running
but experiencing connectivity problems.

An isolated qBittorrent restart has successfully restored
connectivity during previous incidents.

The recovery script is located at:

`scripts/recover-qbittorrent.sh`

### Stage 1

Completed and committed.

- Monitoring data validation.
- Timestamp and freshness checks.
- Potential connectivity fault detection.

### Stage 2

Development in progress.

- Persistent recovery state.
- Fault duration tracking.
- Duplicate and out-of-order sample detection.
- Excessive sample-gap handling.
- Recovery state validation.
- Five-minute persistent fault threshold.
- Refactoring using Bash functions.

Automatic container recovery is not yet enabled.

The recovery script remains observation-only.

## Manual Recovery

If qBittorrent loses connectivity while Gluetun remains healthy,
investigate the current monitoring results.

Where an isolated qBittorrent restart is appropriate:

```bash
docker restart qbittorrent
```

Verify that:

- Gluetun remains healthy.
- qBittorrent reconnects.
- DHT nodes recover.
- VPN protection remains operational.

Gluetun should not be restarted unnecessarily.

## Validation Completed

- RAID storage operational.
- Ethernet-only networking operational.
- Docker services tested following reboot.
- Container configuration survives recreation.
- Pi public IP differs from VPN public IP.
- qBittorrent cannot operate without the VPN.
- Sonarr and Radarr download integration operational.
- Jellyfin media playback operational.
- Remote media access operational.
- Dashboard monitoring operational.
- Recovery Stage 1 validation completed.
- Unpackerr and Sonarr archive extraction validated.
- Unpackerr and Radarr API connectivity validated.

## Known Issues and Historical Incidents

### Unexpected reboot — 2026-07-29

- qBittorrent required a manual restart.
- RAID, temperatures and power-related checks were satisfactory.
- No root cause identified.
- Server returned to normal operation.

Classification: RWT (Returned Working / Tested).

### qBittorrent connectivity

Occasional VPN reconnections have coincided with qBittorrent
remaining firewalled with zero DHT nodes.

Manual qBittorrent restarts have restored connectivity.

Automated detection and recovery safeguards are under development.

### SSH connectivity

Occasional SSH sessions terminate while the server remains operational.

Continue monitoring for recurrence.

## Version Control

Repository: `/srv/home-server`

- Configuration, scripts and documentation maintained in Git.
- Remote repository hosted on GitHub.
- Credentials and runtime state excluded from version control.
- Unpackerr deployment ready for its own Git checkpoint.
- Recovery Stage 2 changes remain in development.

## Next Steps

- Complete recovery Stage 2 refactoring and regression testing.
- Implement safe automatic recovery safeguards.
- Add recovery logging and notifications.
- Include Unpackerr status on the dashboard.
- Validate Radarr archive extraction during normal use.
- Develop a backup strategy.
- Perform disaster recovery testing.
- Convert family VHS/DVD recordings for Jellyfin.
- Develop the personal website.
- Develop the reservoir scraper.
- Review physical enclosure design.
