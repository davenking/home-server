# qBittorrent Connectivity Incident

**Date:** 14 December 2026  
**Status:** Resolved  
**Recovery method:** Manual restart of qBittorrent container only

## Summary

Following an automatic VPN reconnection by Gluetun, qBittorrent remained operational at container level but experienced impaired BitTorrent connectivity.

This is the second documented occurrence of this failure pattern in December 2026.

## Timeline

| Time (UTC) | Event |
|---|---|
| 00:19:04 | Gluetun VPN health check failed |
| 00:19:04 | Automatic VPN reconnection initiated |
| 00:19:09 | MTU discovery failed |
| 00:19:15 | VPN startup health check failed |
| 00:19:15 | Second VPN reconnection initiated using a different endpoint |
| 00:19:18 | MTU discovery succeeded |
| 00:19:20 | Public VPN IP address obtained |
| 16:48 | qBittorrent connectivity failure detected |
| Approximately 17:09 | Successful recovery confirmed |

## Observed Symptoms

- Gluetun container running.
- VPN health reported as healthy.
- qBittorrent container running.
- qBittorrent connection status reported as firewalled.
- DHT node count of zero.
- No active transfers.
- All other monitored Docker containers remained running.

## Investigation

Container start times confirmed that neither Gluetun nor qBittorrent had restarted during the overnight VPN incident.

Gluetun logs confirmed an internal VPN reconnection following repeated health-check failures.

Outbound HTTPS connectivity from within qBittorrent was tested successfully and returned the expected VPN public IP address.

The Raspberry Pi system journal showed no recorded Ethernet disconnection, hardware failure or other obvious system-level fault during the incident.

The dashboard monitoring collector continued to operate successfully.

## Recovery

Only the qBittorrent container was restarted.

`docker restart qbittorrent`

Gluetun, Prowlarr and all other containers were left untouched.

## Recovery Validation

| Measurement | Before recovery | After recovery |
|---|---|---|
| VPN health | Healthy | Healthy |
| Container state | Running | Running |
| Connection status | Firewalled | Connected |
| DHT nodes | 0 | 233 |
| Recovery script decision | Potential fault detected | No potential fault detected |

## Root Cause

The precise root cause of the original VPN interruption remains unknown.

The working hypothesis is that qBittorrent does not always recover its BitTorrent networking correctly following an internal Gluetun VPN reconnection.

The exact time at which qBittorrent connectivity failed was not captured.

This incident is consistent with the previously documented failure investigated on 8 December 2026.

## Conclusions

- Gluetun successfully recovered its VPN connection.
- Container state alone is insufficient to establish operational service health.
- Firewalled status combined with zero DHT nodes remains a useful indicator of a potential connectivity fault.
- Restarting only qBittorrent has now successfully resolved this failure pattern on two documented occasions.
- No Gluetun configuration changes are currently justified by the available evidence.

## Automatic Recovery Development

This incident successfully validated the following components of the developing recovery system against a genuine operational failure:

- Monitoring data collection.
- Dashboard warning indicators.
- Data freshness validation.
- Preliminary safety checks.
- Potential fault detection.
- Recognition of restored connectivity.

Automatic recovery is not yet enabled.

Further development must include data validation, persistent failure detection, startup grace periods, cooldown periods, retry limits and recovery verification.

## Future Improvements

Introduce historical monitoring and event logging to establish when VPN interruptions and subsequent service failures occur.
