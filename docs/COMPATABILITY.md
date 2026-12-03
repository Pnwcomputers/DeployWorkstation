# Compatibility

## Operating Systems (v5.5)
| System | Support | Notes |
|--------|---------|-------|
| Windows 11 | ✅ Full | |
| Windows 10 1809 (build 17763) and later | ✅ Full | |
| Windows 10 1507 - 1803 | ⚠️ Legacy mode | No app install/update (winget needs 1809+). Store apps removed for the current user only on 1607 and earlier |
| Windows 8.1 | ⚠️ Legacy mode | Store app removal for the current user plus deprovisioning; no capability removal |
| Windows 7 SP1 + WMF 5.1 | ⚠️ Legacy mode | No Store apps exist; McAfee, OneDrive OEM and configuration only |
| PowerShell 3.0 / 4.0 | ❌ | Requires Windows PowerShell 5.1 |

Policies under `HKLM\Software\Policies\Microsoft\Windows\CloudContent` are honoured on Enterprise and Education only; Home and Pro rely on the per-profile settings the script also writes.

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
