# Compatibility

## Operating Systems (v5.6)
| System | Support | Notes |
|--------|---------|-------|
| Windows 11 21H2 - 25H2 and later | ✅ Full | x64 and ARM64. Release, update revision and architecture are logged |
| Windows 10 1809 (build 17763) and later | ✅ Full | |
| Windows 10 1507 - 1803 | ⚠️ Legacy mode | No app install/update (winget needs 1809+). Store apps removed for the current user only on 1607 and earlier |
| Windows 8.1 | ⚠️ Legacy mode | Store app removal for the current user plus deprovisioning; no capability removal |
| Windows 7 SP1 + WMF 5.1 | ⚠️ Legacy mode | No Store apps exist; McAfee, OneDrive OEM and configuration only |
| PowerShell 3.0 / 4.0 | ❌ | Requires Windows PowerShell 5.1 |

Policies under `HKLM\Software\Policies\Microsoft\Windows\CloudContent` are honoured on Enterprise and Education only; Home and Pro rely on the per-profile settings the script also writes.

## Windows 11 release differences (v5.6)
| Item | Applies to | Edition | How |
|------|-----------|---------|-----|
| Mail and Calendar | 21H2 - 23H2 images | All | Removed as a Store app (support ended Dec 31, 2024) |
| Cortana | 21H2 - 23H2 images | All | Removed as a Store app (not preinstalled on 24H2+) |
| Legacy Copilot sidebar | Win10 21H2+, Win11 22H2 - 23H2 | Pro, Enterprise, Education | `TurnOffWindowsCopilot` = 1 in every profile (the newer Copilot app is removed as a package) |
| Teams Chat icon | Win11 21H2+ (build 22000) | Pro, Enterprise, Education | `HKLM\...\Windows Chat` `ChatIcon` = 3 |
| Widgets | Win11 21H2+ (build 22000) | Pro, Enterprise, Education | `HKLM\...\Dsh` `AllowNewsAndInterests` = 0 |
| Recall | Win11 24H2+ (build 26100, KB5055627 and later) | Pro, Enterprise, Education | `HKLM\...\WindowsAI` `AllowRecallEnablement` = 0; deletes any saved snapshots, finishes after a restart |
| winget bootstrap | Images without a current App Installer (common on fresh 21H2/22H2 and LTSC) | All | Dependencies from the winget release installed first; App Installer provisioned for all users |

Policy values are written on Home too but have no effect there; the log flags each one. Settings a build doesn't have are skipped and shown as skipped in the report.

# Hardware Compatibility

## Tested Systems
| Manufacturer | Model | Windows 10 | Windows 11 | Notes |
|--------------|-------|------------|------------|-------|
| Dell | OptiPlex 7090 | ✅ | ✅ | Full compatibility |
| HP | EliteDesk 800 | ✅ | ✅ | BIOS update recommended |
| Lenovo | ThinkCentre M920 | ✅ | ⚠️ | Driver issues with Win11 |

## Known Issues
- Surface devices: Touch driver conflicts
- Gaming laptops: Manufacturer software conflicts
