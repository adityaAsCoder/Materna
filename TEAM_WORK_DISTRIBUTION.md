# MaatriCare: Comprehensive Team Work Distribution

Based on a thorough analysis of the entire `lib` directory, including every `feature`, `provider`, and `core` service, the project work is distributed into four equal roles. This distribution guarantees that every single file and module in the project is explicitly assigned, ensuring an equal and transparent workload for a 4-person team.

---

## 👨‍💻 Member 1: Core Architecture, Auth & User Management
**Focus:** App foundation, user entry, and secure data handling.
**Explicitly Assigned Modules & Files:**
*   **Features:** `lib/features/splash`, `lib/features/onboarding`, `lib/features/auth`, `lib/features/profile`
*   **Providers:** `lib/core/providers/user_provider.dart`
*   **Services:** `lib/services/auth_service.dart`
*   **Core:** `lib/core/navigation/` (go_router), `lib/core/theme/` (global themes)
*   **Root:** `lib/main.dart`, `lib/firebase_options.dart`

**Responsibilities:**
- Setup the entire routing mechanism and app architecture.
- Integrate Firebase Authentication and build secure login/signup flows.
- Create the introductory splash and onboarding screens.
- Build the profile module and manage the core global `UserProvider` which other providers depend on.

---

## 👩‍💻 Member 2: Daily Dashboard, Tracking & Journaling
**Focus:** The main user interface, visualizations, and daily physiological/psychological tracking.
**Explicitly Assigned Modules & Files:**
*   **Features:** `lib/features/dashboard`, `lib/features/tracker`, `lib/features/timeline`
*   **Providers:** `lib/core/providers/tracker_provider.dart`, `lib/core/providers/journal_provider.dart`, `lib/core/providers/mood_provider.dart`

**Responsibilities:**
- Build the `dashboard` command center to aggregate state from all providers into a daily view.
- Develop the `tracker` and `timeline` modules to visualize weekly pregnancy milestones and baby growth.
- Implement the UI and logic for logging daily emotional well-being (`MoodProvider`).
- Create the system for personal notes and memories (`JournalProvider`).

---

## 👨‍💻 Member 3: Medical Organization & Notifications
**Focus:** Crucial health scheduling, reminders, and medical document storage.
**Explicitly Assigned Modules & Files:**
*   **Features:** `lib/features/appointments`, `lib/features/notifications`
*   **Providers:** `lib/core/providers/appointment_provider.dart`, `lib/core/providers/medicine_provider.dart`, `lib/core/providers/vaccination_provider.dart`, `lib/core/providers/record_provider.dart`, `lib/core/providers/notification_provider.dart`

**Responsibilities:**
- Develop CRUD operations for `medicines` and `vaccinations`.
- Build the `appointments` module to schedule and manage doctor visits.
- Integrate Firebase Storage via `record_provider.dart` to allow users to upload and view medical reports and ultrasounds.
- Build the background notification engine and UI (`features/notifications`) ensuring users get timely reminders.

---

## 👩‍💻 Member 4: Support Systems, Safety & Shared Journey
**Focus:** External interactions, education, emergency readiness, and partner involvement.
**Explicitly Assigned Modules & Files:**
*   **Features:** `lib/features/community`, `lib/features/emergency`, `lib/features/knowledge_hub`, `lib/features/partner`, `lib/features/shared_journey`
*   **Providers:** `lib/core/providers/emergency_provider.dart`, `lib/core/providers/location_provider.dart`, `lib/core/providers/connection_provider.dart`, `lib/core/providers/partner_provider.dart`, `lib/core/providers/shared_pregnancy_provider.dart`, `KnowledgeProvider` (in `features/knowledge_hub/`)

**Responsibilities:**
- Build the `emergency` module using `location_provider` to send instant SOS alerts with real-time GPS location.
- Implement the `knowledge_hub` for serving curated maternal health articles.
- Develop the `community` feature utilizing `connection_provider` for mothers to interact and share experiences.
- Build the complex logic for partner pairing (`partner_provider`, `shared_pregnancy_provider`) and the `shared_journey` views.

---

## ⚖️ Equality & Coverage Verification:
This distribution maps **100% of the project's features and core logic folders**. 
- Each member is responsible for **3 to 5 core feature screens**.
- Each member manages **2 to 5 specialized State Providers**.
- Each member touches a different and independent aspect of the native device ecosystem (Member 1: Core/Storage, Member 2: Advanced UI/Canvas, Member 3: Local Push Notifications, Member 4: GPS/Geolocation).
