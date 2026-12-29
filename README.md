# GeoShift

GeoShift is a macOS menu bar app that sets the Mac's system location, runs two time zones side by side, and switches between Light and Dark appearance at sunrise and sunset.

![Overview](docs/screenshots/overview.png)

## Features

- **System location.** Pick a point on the map, search for a place, or type coordinates. GeoShift sets it as the location macOS reports to apps, checks the result with Core Location, and can restore the original configuration.
- **Two time zones.** The *Disguise time zone* is the Mac's system time zone. The *Actual time zone* is the one you live by: it drives the menu bar clock and the automatic appearance.
- **Automatic appearance.** Light at sunrise and Dark at sunset, calculated for the city of the Actual time zone. You can also keep Light or Dark on all the time.
- **Menu bar clock.** Four styles, from a single icon to the full date. It updates once a minute.
- **Launch at login.** Optional.

## Requirements

- macOS 27
- An Apple Silicon Mac for the prebuilt app
- Xcode Command Line Tools, to set or restore the system location: `xcode-select --install`

## Install

1. Download the zip from the [latest release](https://github.com/mahdjalili/geoshift/releases/latest), unzip it, and move `GeoShift.app` to Applications.
2. Open it once. macOS blocks it because the app is not notarized by Apple.
3. Go to System Settings → Privacy & Security and click **Open Anyway**.

GeoShift asks for these permissions when it needs them:

| Permission | Used for |
| --- | --- |
| Automation → System Events | Switching between Light and Dark |
| Location Services | Showing the current system location and checking a change |
| Administrator password | Setting or restoring the system location, and changing the system time zone |

After an update, macOS may ask for these permissions again.

## System Location

![System Location](docs/screenshots/system-location.png)

1. Open the System Location page and choose a point: click or long-press the map, search for a place, or enter a latitude (−90 to 90) and longitude (−180 to 180).
2. Click **Set System Location** and enter an administrator password.
3. GeoShift waits for a new Core Location reading and reports success when it is within 25 m of the point.

**Restore Real Location** puts the original configuration back. The location you set stays active after you close the window or quit the app, so restore it when you are done. Changing the location does not change the time zone.

GeoShift changes the simulated location settings of the macOS location service (`locationd`) and restarts it. Apps that use Core Location are affected, but some apps cache their position or use another source, such as your IP address. The original configuration is saved in `/var/db/mac-location-control`; keep that folder until you have restored your location.

### Place Search

![Place search](docs/screenshots/place-search.png)

Search uses [OpenStreetMap](https://www.openstreetmap.org/copyright) Nominatim. Your search text is sent to that service; your coordinates are not. In line with the [Nominatim usage policy](https://operations.osmfoundation.org/policies/nominatim/), GeoShift sends a request only when you press Return or click the search button, at most once per second.

To use another HTTPS service with the same API:

```bash
defaults write local.dongba.appearance geocodingEndpoint 'https://your-service/search'
```

## Time Zones

![Time zones](docs/screenshots/timezone.png)

| | Disguise time zone | Actual time zone |
| --- | --- | --- |
| Changes the Mac's system clock | Yes | No |
| Drives the GeoShift clock and appearance | No | Yes |
| Needs an administrator password | Yes | No |

Click **Change…** to search by city, time zone identifier, or region name, such as "New York", "Asia/Tokyo", or "Eastern Time". Daylight saving time is included. The Actual time zone is Taipei until you change it.

## Appearance

![Appearance](docs/screenshots/appearance.png)

In automatic mode, GeoShift calculates sunrise and sunset from the city coordinates in the system's `zone.tab`. If the Mac is set to New York at noon while your Actual time zone is Taipei at midnight, the appearance is Dark.

GeoShift turns off the macOS **Auto** appearance setting while it runs, so the two do not compete. Turn it back on in System Settings → Appearance if you stop using GeoShift.

## Menu Bar

![Menu bar styles](docs/screenshots/menu-bar.png)

| Style | Example |
| --- | --- |
| Compact (default) | `☀ 10:54`, or `☀ 10:54⁺¹` when the Actual time zone is a day ahead |
| Two Lines | `Thu 12/3` above `10:54` |
| Icon Only | `☀` or `☾` |
| Full | `☀ Thu Dec 3 10:54` |

Hover over the clock to see the city and full date. GeoShift stays in the menu bar when you close its window; choose **Open Main Window…** from its menu to open it again.

## Security

GeoShift changes the system location through a helper script that runs as root after you enter an administrator password. The script is inside the app bundle, and the app does not check it before running it. Another program running under your account could replace it and gain root access the next time you authenticate. Only use GeoShift on a Mac where you trust the installed software.

The app is ad-hoc signed. Each release includes a SHA-256 checksum, and GitHub Actions builds the zip from the tagged source.

## Build from Source

```bash
make        # build build/GeoShift.app
make run    # build and open the app
make test   # run the time zone, sunrise and sunset, and menu bar tests
make dist   # build the release zip and its checksum in build/dist
make clean  # delete build/
```

### Releases

The version comes from the git tag. Pushing a tag builds the app, runs the tests, and publishes a GitHub release with the zip:

```bash
git tag v1.1.0
git push origin v1.1.0
```

## License

[MIT](LICENSE)

## Credits

Forked from [GeoShift](https://github.com/a1024053774/GeoShift) by LuckyE and continued here.
