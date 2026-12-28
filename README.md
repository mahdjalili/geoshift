# GeoShift

> English version of [a1024053774/GeoShift](https://github.com/a1024053774/GeoShift) by LuckyE. The interface, messages, and documentation are translated from Chinese.

A menu bar and window utility for setting the Mac's system location, adjusting time zones, and switching between light and dark appearance. It stays in the menu bar after you close the window.

The default actual time zone is Taipei. Both time zones can be changed in the menu; they are not hard-coded to UTC+8 or New York.

## Feature Overview

| Module | Main capabilities | Permissions and boundaries |
| --- | --- | --- |
| **System Location** | Click or long-press on the map to pick a point, search places (OpenStreetMap Nominatim), enter latitude and longitude directly (latitude `−90 to 90`, longitude `−180 to 180`), verify distance with Core Location (≤ 25 m), and restore the original location configuration with one click | Setting or restoring requires administrator authentication; reading the current system location requires Location Services permission; changing the location does not change the time zone automatically |
| **Dual Time Zone Clock** | The **Disguise time zone** changes the Mac's system time zone; the **Actual time zone** is used for the menu bar clock and sunrise/sunset calculations; time zones can be searched by city name, time zone identifier, and English region name (for example "New York", "Tokyo", "Shanghai", "York", "Eastern Time"), including automatic daylight saving offsets | Changing the Disguise time zone requires confirmation and an administrator password; changing the Actual time zone only requires confirmation and does not change the system time zone |
| **Light/Dark Appearance** | Automatically switch between Light and Dark at sunrise and sunset based on the Actual time zone city's coordinates (from the system `zone.tab`), or manually fix Light or Dark | Requires allowing control of System Events in System Settings → Privacy & Security → Automation |
| **Menu Bar and Launch** | The menu bar shows the Actual time zone time and the current appearance icon; the default Compact style takes only about 70 pt and adds `+1`/`−1` across days; it can be changed to Two Lines, Icon Only, or Full (updates on each minute boundary, with no polling at other times); supports launch at login | Stays in the menu bar after closing the main window; reopen the main window with `⌘O` or by clicking the Dock or menu bar icon |

## Screenshots

These screenshots are from the original Chinese version. The layout is the same.

### Overview

Clocks, time difference, today's sunrise and sunset, and the system location status for both time zones.

![Overview](docs/screenshots/overview.png)

### System Location and Coordinate Verification

![System Location and coordinate verification](docs/screenshots/system-location.png)

### Global Place Search

![Global place search](docs/screenshots/place-search.png)

### Time Zones

![Time zones](docs/screenshots/timezone.png)

### Appearance

Appearance mode, the system's current appearance, the next switch time, and today's sunrise and sunset timeline.

![Appearance](docs/screenshots/appearance.png)

### Menu Bar Styles

![Menu bar styles](docs/screenshots/menu-bar.png)

## Menu Bar

The macOS menu bar already has a system clock in the top-right corner, so GeoShift uses the **Compact** style by default: it shows only the Actual time zone time, for example `☀ 10:54`. When the Actual time zone and the system clock are not on the same day, a small `+1` or `−1` is added after the time, meaning the Actual time zone is already on the next or previous day. The full city, date, and weekday appear in the hover tooltip and the first line of the drop-down menu.

The Menu Bar page in the window lets you choose other styles:

| Style | Display | Approximate width |
| --- | --- | --- |
| Compact (default) | `☀ 10:54`, `☀ 10:54⁺¹` when crossing a day | 70–80pt |
| Two Lines | Top line `Thu 12/3`, bottom line `10:54` | 75pt |
| Icon Only | `☀` or `☾` | 30pt |
| Full | `☀ Thu Dec 3 10:54` | 155pt |

## System Location

From the menu bar, System Location lets you enter coordinates, apply the location selected in the window, and restore the original location. On the System Location page in the main window, you can search for places (press Return or click the search button), click or long-press on the map to pick a point, or enter latitude and longitude directly. After you pick a point, a red pin, the selected coordinates badge, and a prompt to apply appear.

After selecting a location, click Set System Location. Administrator authentication is required; the Current System Location in the window comes from Core Location, and verification succeeds only after a new reading arrives that is within 25 m of the target. Changing the location does not change the time zone automatically.

The first change saves the state of the original simulated configuration, and later updates keep this backup. Restore Real Location restores the original configuration. Closing the window or quitting the app keeps the location you set. This merged version shares the same restore record with the earlier Mac Location tool, so locations set earlier can still be restored.

The original author verified version 2.1.0 on macOS 27.0. It changes locationd's simulated configuration and restarts the location service, which affects apps that use system Core Location; it cannot guarantee that every app refreshes its cache immediately or uses the same location source. The restore record is stored in `/var/db/mac-location-control` and is accessible only to administrators. Keep this record until the restore succeeds.

Place search uses OpenStreetMap Nominatim, and the map uses MapKit. Search terms are sent to the search service; the current system coordinates are not sent with them. Do not search for private or confidential information. In line with the [Nominatim usage policy](https://operations.osmfoundation.org/policies/nominatim/), this app makes requests only when you click search or press Return, at most once per second, caches identical queries within the same run, and does no autocomplete or batch queries. Result attribution and license are at [OpenStreetMap](https://www.openstreetmap.org/copyright). This is a personal-use build; re-evaluate the search service capacity before public distribution.

The search service can be switched to an HTTPS service compatible with the Nominatim API without rebuilding:

```bash
defaults write local.dongba.appearance geocodingEndpoint 'https://your-service/search'
```

Changes take effect after you quit and reopen the app.

## Two Time Zones

The **Disguise time zone** changes the Mac's system time zone. The system clock and the time in the top-right corner of the menu bar both change to that city's local time. After you select it, you must confirm and then enter an administrator password.

The **Actual time zone** does not change the system time zone. The time this app shows in the menu bar and the Light/Dark switching are both calculated from it. After you select it, you only need to confirm; no administrator password is required.

Clicking Change… on the Time Zones page in the window opens a searchable time zone list grouped by continent. It matches city names, time zone identifiers, and English region names, for example "New York", "Tokyo", "Shanghai", "York", and "Eastern Time". The time zone menu in the menu bar is still grouped by continent. Offsets come from the system time zone database, so New York is UTC-4 during daylight saving time and UTC-5 in winter.

Automatic Light/Dark switching follows sunrise and sunset in the Actual time zone. City coordinates come from the system `zone.tab`, not fixed times of 7:00 and 19:00. For example, if the system time zone is set to noon in New York while the Actual time zone is the middle of the night in Taipei, the menu bar shows Taipei time and the appearance is Dark. The Overview and Appearance pages in the window show today's sunrise, sunset, and the current time on a 24-hour timeline; on daylight saving switch days the day has only 23 or 25 hours, with ticks spaced by actual clock time. Current on the Appearance page reads the system's real appearance, and if a switch fails (for example, without permission to control System Events), the reason is shown there. You can also fix Light or Dark in the Appearance menu in the menu bar or on the Appearance page in the window.

The clock updates at each new minute in the Actual time zone and does not poll at other times.

## Installation

The upstream [GitHub Releases](https://github.com/a1024053774/GeoShift/releases) provide only the original Chinese build (Apple Silicon); to use the English version, build from source. The current personal build requires macOS 27 and Command Line Tools. The macOS 13 support of version 1.0 does not apply to this merged version.

```bash
make
open build/GeoShift.app --args --show-window
```

Move `build/GeoShift.app` to Applications. Allow this app to control System Events to switch appearance, and allow GeoShift to read your location in System Settings → Privacy & Security → Location Services to verify results. Setting the system location and changing the system time zone require administrator authentication.

The location authorization bridge uses the deprecated `AuthorizationExecuteWithPrivileges` for local builds. Replace it with a signed `SMAppService` privileged helper before a formal release.

`make run` builds and opens the app. `make test` runs checks for time zones, daylight saving time, sunrise and sunset, menu bar text, and time zone search. `make clean` deletes `build/`.

## License

[MIT](LICENSE)
