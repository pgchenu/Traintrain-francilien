# Traintrain-francilien

**A NATIVE mobile application providing real-time and scheduled public transportation tracking information for the Île-de-France region, specifically designed to supplement critical data that the official Île-de-France Mobilités services may lack, ensuring seamless async and offline cached information access.**

## Project Overview
Traintrain-francilien is designed to offer detailed, reliable, and robust train service status updates. It currently integrates multiple data sources and services to ensure accurate information, including:
*   **Real-time Tracking:** Providing Live Train Tracking details.
*   **Disruption Management:** Displaying detailed information on service disruptions.
*   **Schedule View:** Allowing users to view upcoming departures and departure boards.
*   **Interactive Mapping:** (Future Scope) Enhancing geographical context for service disruptions.
*   **backend:** a docker-ready server for the app to connect to (it parses the large GTFS file from Île-de-France mobilités and gives a cache for the realtime API)

## Project Structure
The codebase is divided into specialized modules to manage complexity:

- **`Models/`**: Contains data structures (e.g., `Disruption.swift`, `DepartureCache.swift`) defining the application's data schema.
- **`Services/`**: This core layer handles external API interactions and business logic. Key services include:
    - `NavitiaService`: The primary service for real-time journey planning and catalogue data.
    - `DisruptionService`: Logic for processing and displaying service disruption alerts.
    - `BackgroundRefreshService`: Manages background data updates to ensure freshness.
- **`ViewModels/`**: Responsible for preparing business data for presentation, following the MVVM pattern (e.g., `HomeViewModel.swift`).
- **`Views/`**: Contains the UI components and views, separated by functional area (e.g., `Home/`, `LineDetail/`, `Settings/`).
- **`Utilities/`**: Holds reusable constants and helper functions.

## Dependencies and Data Flow
The application primarily relies on **Navitia Catalog** for core scheduling and uses **SwiftData** for persistent local caching (`DepartureCache`) to ensure offline reliability.

## Remaining Development Tasks (To Review Before Publication)

**Mainly someone with an Apple developer account**

1. **Testing Coverage:** Implementing thorough unit and integration tests for all services and view models to ensure stability across all corner cases.
2. **Error Handling Polish:** Enhancing user feedback mechanics for various network failures or missing data.
3. **User Onboarding & Content:** Developing a complete onboarding experience and enriching static content (e.g., detailed help articles).
4. **Internationalization (i18n):** Full localization support for all user-facing strings beyond the initial launch languages.
5. **Code Refactoring:** Consolidating internal logic and optimizing resource usage to meet high performance metrics required for public consumption.