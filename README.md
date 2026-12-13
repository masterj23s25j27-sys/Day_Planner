# Day Planner · MomMyLife

MomMyLife is a Flutter day planner for Android 10 and later.

- **Today** shows your agenda and completion progress.
- **Planner** combines a monthly calendar, an upcoming agenda, and category filters for classes, appointments, work, future work, and personal plans.
- **Activity** shows screen-on time, foreground app usage, and daily steps.
- **Utilities** includes a five-day weather forecast, a 25-minute focus timer, and quick notes.

## Screenshots

The screenshots were rendered from the Flutter app at a phone viewport using sample plans, activity metrics, and weather data.

| Today | Planner | Upcoming agenda |
| --- | --- | --- |
| <img src="docs/screenshots/today.png" width="240" alt="Today dashboard with agenda and progress"> | <img src="docs/screenshots/planner.png" width="240" alt="Monthly calendar and selected day's agenda"> | <img src="docs/screenshots/upcoming.png" width="240" alt="Upcoming agenda with category filter"> |

| Activity | Utilities | Five-day forecast |
| --- | --- | --- |
| <img src="docs/screenshots/activity.png" width="240" alt="Screen time, foreground app usage, and daily steps"> | <img src="docs/screenshots/utilities.png" width="240" alt="Utilities with city search, focus timer, and quick notes"> | <img src="docs/screenshots/weather-forecast.png" width="240" alt="Sample current conditions and five-day forecast"> |

| New plan | Edit plan | Plan actions |
| --- | --- | --- |
| <img src="docs/screenshots/new-plan.png" width="240" alt="New plan form"> | <img src="docs/screenshots/edit-plan.png" width="240" alt="Edit plan form"> | <img src="docs/screenshots/plan-actions.png" width="240" alt="Plan menu with edit and delete actions"> |

| Date picker | Time picker | Weather location |
| --- | --- | --- |
| <img src="docs/screenshots/date-picker.png" width="240" alt="Date picker for a plan"> | <img src="docs/screenshots/time-picker.png" width="240" alt="Time picker for a plan"> | <img src="docs/screenshots/weather-search.png" width="240" alt="Weather city search dialog"> |

| Delete plan |
| --- |
| <img src="docs/screenshots/delete-plan.png" width="240" alt="Delete plan confirmation"> |

## Install

Download [MomMyLife.apk](MomMyLife.apk) to install on Android 10 or later. [Daymark.apk](Daymark.apk) is an earlier build with the same Android package ID. Android treats the two APKs as versions of the same app.

## Run or build

Install Flutter, Java 17, and the Android SDK with Android API 36. Connect an Android device or start an emulator, then run the following from the project folder.

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. The release
build uses the Android debug signing key for direct installation. Configure your
own signing key before publishing or distributing official updates.

## Activity data

Enable MomMyLife in Android **Usage Access** from the Activity tab. The date selector
shows up to seven days using the usage events the device retains. Android may
report package IDs for apps whose display names are unavailable. Screen-on time
and foreground app time are calculated independently.

Grant physical activity access on a device with a hardware step counter. Steps
are recorded while MomMyLife is open. Planner entries, notes, and step totals are
stored on the device. Weather needs an internet connection and uses the city
entered in the app through [Open-Meteo](https://open-meteo.com/).
