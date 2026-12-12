# CampusStay

**CampusStay** is an Android mobile platform designed for college students and hostel/PG property owners to discover verified student accommodations, match with compatible roommates, coordinate shared expenses, and communicate securely in one place.

---

## About the App

### For Students
- **Nearby Room & PG Discovery:** Browse verified student accommodations sorted by GPS proximity with interactive OpenStreetMap walking routes from your location.
- **Smart Roommate Matching:** Find compatible roommates using multi-factor preference matching across budget, sleep habits, cleanliness, and social preferences without exposing private phone numbers or emails.
- **Real-Time Messaging:** Chat directly with property owners and matched roommates, including photo attachments.
- **Shared Bills & Expenses:** Track monthly rent, shared utilities, and split bills transparently with roommates.
- **Digital Leases, Reviews & Support:** Review tenancy details, post verified tenant ratings, request room exits, and track SLA-backed support tickets.

### For Property Owners
- **Property & Room Management:** Publish room listings with photos, pricing, capacity, amenities, and real-time availability.
- **Booking & Tenant Management:** Review booking requests, handle room exit requests, and communicate with tenants in real time.
- **Private Document Handling:** Identity and lease documents stay protected in private access-controlled storage.

### Built-In Privacy & Release Security
- Private identity and lease documents are never exposed in public storage buckets.
- Official Android releases are signed with a single permanent certificate (`com.campusstay.app`) and published with SHA-256 checksums (`SHA256SUMS.txt`) and verified release metadata (`release-metadata.json`).

---

## Download & Install (Android)

- **Download Latest Android APK:** [https://github.com/bharath0990/Campus_Stay/releases/latest](https://github.com/bharath0990/Campus_Stay/releases/latest)
- **All Releases / Version History:** [https://github.com/bharath0990/Campus_Stay/releases](https://github.com/bharath0990/Campus_Stay/releases)
- **Android Application ID:** `com.campusstay.app`
- **Minimum Supported Android Version:** Android 7.0 (API level 24)
- **Target Android Version:** Android 16 (API level 36)
- **Current App Version (`pubspec.yaml`):** `1.0.0+1` *(check the Latest Release page above for the newest published tag)*

> [!WARNING]
> **Security Notice:** Download CampusStay Android APKs **only** from the official GitHub Releases page (`https://github.com/bharath0990/Campus_Stay/releases`). Never install APK files from unofficial third-party sites, forwarded messaging links, or temporary GitHub Actions artifacts.

### Installation Steps
1. Open the [Latest Release](https://github.com/bharath0990/Campus_Stay/releases/latest) page and download `CampusStay-v<version>.apk` along with `SHA256SUMS.txt`.
2. *(Recommended — Manual Verification)* Verify the APK's SHA-256 checksum manually against `SHA256SUMS.txt` before installing (browser downloads are not automatically byte-verified before Android's installer opens).
3. Tap the downloaded `.apk` file to launch Android's **Package Installer**.
4. When prompted, allow **Install unknown apps** for your browser or file manager and confirm installation.

### Verify APK Checksum (`SHA256SUMS.txt`)
- **Linux / macOS:**
  ```bash
  sha256sum -c SHA256SUMS.txt
  ```
- **Windows PowerShell:**
  ```powershell
  Get-FileHash .\CampusStay-v<version>.apk -Algorithm SHA256
  Get-Content .\SHA256SUMS.txt
  ```

### Updating the App
- Open **Profile → App Updates** inside CampusStay and tap **Check for Updates**.
- If a newer verified stable GitHub release is available, tap **Download Update** to open the official release page in your browser and install via Android's Package Installer.
- Official updates signed with the same permanent key preserve your existing app data automatically.

---

For release signing, CI automation, and release publishing reference, see [GITHUB_ANDROID_RELEASE_AND_UPDATE_GUIDE.md](GITHUB_ANDROID_RELEASE_AND_UPDATE_GUIDE.md).
