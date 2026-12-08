# Google Cloud setup for Student Checker

Student Checker signs in with your Google account and reads and writes your spreadsheets through the Google Sheets API. Google only allows that for an app registered in a Google Cloud project, so you register your own copy once. It takes about 15 minutes and costs nothing.

You need a Google account and a Mac with this repository and Xcode.

## 1. Create a project

1. Open <https://console.cloud.google.com/> and sign in with the Google account that owns your spreadsheets.
2. Open the project picker at the top of the page and choose **New project**.
3. Name it, for example `Student Checker`, and choose **Create**.
4. Make sure the new project is selected in the project picker before you go on.

## 2. Enable the Google Sheets API

1. Open **APIs & Services → Library**.
2. Search for **Google Sheets API**, open it and choose **Enable**.

## 3. Set up the OAuth consent screen

The current console calls this area **Google Auth Platform**, with the pages **Branding**, **Audience**, **Data Access** and **Clients**. Open it from the menu (**APIs & Services → OAuth consent screen** leads there too).

1. If the console asks you to get started, choose **Get started** and fill in:
   - **App name:** `Student Checker`;
   - **User support email:** your email;
   - **Audience:** **External**;
   - **Contact information:** your email.
   Agree to the policy and choose **Create**.
2. Open **Audience**. Leave the publishing status at **Testing**. Under **Test users** choose **Add users**, enter your own email and save.
3. Open **Data Access** and choose **Add or remove scopes**. Find `https://www.googleapis.com/auth/spreadsheets` (Google Sheets API, "See, edit, create, and delete all your Google Sheets spreadsheets"), tick it, choose **Update**, then **Save**.

## 4. Create the iOS client

1. Open **Clients** and choose **Create client**.
2. **Application type:** **iOS**.
3. **Name:** for example `Student Checker iOS`.
4. **Bundle ID:** `com.devrdn.studentchecker`.
5. Choose **Create**, then open the new client. Keep its page open: you need two values from it.
   - **Client ID**, which ends in `.apps.googleusercontent.com`;
   - **iOS URL scheme**, which starts with `com.googleusercontent.apps.`. It is the client ID turned around: `com.googleusercontent.apps.` followed by the part of the client ID before `.apps.googleusercontent.com`.

## 5. Put the client into the app

1. In the repository, copy `Config/Google.local.xcconfig.example` to `Config/Google.local.xcconfig`:

   ```
   cp Config/Google.local.xcconfig.example Config/Google.local.xcconfig
   ```

2. Open `Config/Google.local.xcconfig` and replace the placeholders:
   - `GOOGLE_CLIENT_ID` = the **Client ID**;
   - `GOOGLE_REVERSED_CLIENT_ID` = the **iOS URL scheme**.

   For a client ID `1234-abcd.apps.googleusercontent.com` the file reads:

   ```
   GOOGLE_CLIENT_ID = 1234-abcd.apps.googleusercontent.com
   GOOGLE_REVERSED_CLIENT_ID = com.googleusercontent.apps.1234-abcd
   ```

3. Build and run the app from Xcode. `Config/Google.local.xcconfig` is ignored by git, so your client ID stays on your Mac.

Without this file the app still builds and runs, but it shows that Google sign-in is not configured.

## 6. Sign in

1. In the app, choose to sign in with Google and pick the account you added as a test user.
2. Google warns that it has not verified the app. That is expected for your own app in Testing: choose **Continue**.
3. Leave the box for access to your Google Sheets ticked. Without it the app cannot sync and signs you out again.

## Sign in again every week

While the app is in **Testing**, Google lets a sign-in last 7 days. After that the app stops syncing and asks you to sign in again. Nothing you recorded is lost: it syncs once you sign in.
