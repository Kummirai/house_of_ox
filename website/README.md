# House of Ox website

Static marketing/download site for the House of Ox apps.

## Host on GitHub Pages
1. Push this repo to GitHub.
2. In GitHub repo settings, enable **Pages**.
3. Set source to the default branch and folder `/website`.
4. The site will serve `index.html` and `version.json`.

## Release flow (GitHub Releases)
1. Bump versions in:
   - `customer/app.json` (`expo.version`)
   - `driver/app.json` and `driver/package.json` (`version`)
   - `admin/app.json` (`expo.version`)
2. Build APKs:
   - `cd customer && npm run build:production`
   - `cd driver && npm run build:production`
   - `cd admin && npm run build:production`
3. Create a GitHub Release **per app** using namespaced tags, and upload each APK asset named:
   - tag `customer-v1.0.0` -> `house-of-ox-customer.apk`
   - tag `driver-v1.0.0` -> `house-of-ox-driver.apk`
   - tag `admin-v1.0.0` -> `house-of-ox-admin.apk`
4. Update `website/version.json` with the new versions, release notes, and **tag-specific** APK URLs using the pattern:
   `https://github.com/Kummirai/house_of_ox/releases/download/<app-tag>/<asset>.apk`
   Do **not** use `releases/latest`, since each app has its own namespaced release.
5. Commit and push. The website and in-app update checks will point to the new release.

## In-app update checks
Each app reads `website/version.json` on launch (via the hosted Pages URL in `src/services/app-version.ts`) and shows an update prompt when a newer version is available.
