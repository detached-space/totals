# Privacy Policy for Totals

Effective date: August 17, 2026

Totals is a personal finance application published by Detached. This Privacy Policy explains how Totals accesses, uses, stores, and shares data when you use the Android application package `detached.totals`.

## Summary

- Totals is designed to work primarily on-device.
- For core SMS-based transaction tracking, supported bank SMS messages are read, parsed, and stored locally on your device. Those SMS contents are not sent to our servers for normal transaction tracking.
- Some optional features use the internet:
  - Payment verification can send the image, payment reference, selected account number, and selected bank identifier you submit to our verification service to process your request.
  - Shared expenses lets you split expenses with friends in end-to-end encrypted groups. The Totals Engine relays encrypted payloads it cannot read, and push notifications are doorbell pings that do not include expense content.
  - Data Sync (optional, off by default) lets you push selected local records to a third-party server you configure. Only the fields and records your rules select are sent, to the destination you specify; Totals does not control or secure that destination.
  - Telegram Backup is an optional advanced feature that encrypts a full backup, including retained original source SMS messages, saved Spending Map coordinates, and custom place names, on-device and sends the encrypted file and encrypted backup index to a private Telegram bot chat you connect. The recovery key is not sent to Telegram.
  - Spending Map is an optional, off-by-default advanced feature that captures precise location when a new debit or credit transaction is recorded and stores the coordinates and any custom place names you create locally to render a personal transaction map. Saved location data for included transactions is also included when you create a manual export or an encrypted full backup. When Totals requests map content, location-related request data is sent directly to Google Maps Platform; custom place names are not sent to Google. Totals does not send transaction amounts, balances, account details, payment references, categories, notes, SMS contents, or any other financial data to Google, Overture Maps, Addis Ababa Cadaster, a Totals server, or any other service to make Spending Map work. Approximate Addis Ababa subcity labels and supported Ethiopian city labels are resolved on-device from bundled Overture Maps and Addis Ababa Cadaster data, so Totals does not contact those sources at runtime for those labels.
  - An optional identity backup vault lets you restore your shared-expense identity and group keys on a new device using a recovery code shown to you in the app plus a PIN you choose. Vault contents are encrypted on-device before being uploaded.
  - The app may download updated SMS parsing patterns and bank configuration files from our servers during setup, refresh, or manual update actions. This does not upload your SMS contents.
- Totals does not require account registration.
- Totals does not use advertising SDKs or analytics telemetry to profile you.

## Data We Access

- SMS messages and SMS-derived transaction data from supported bank notifications.
- When you open Teach a bank, the sender, text, and date of the other SMS messages on your device, to find banks Totals can't read yet. This happens on your device. Totals keeps only the messages you teach it from or mark as not a payment.
- Financial information derived from those messages, such as transaction amount, balance, date, account numbers, sender or receiver labels, and references.
- Camera access for QR scanning and for capturing an image in the payment verification feature.
- Images you choose to capture or submit for payment verification.
- Payment verification inputs, such as payment references, selected account numbers, and bank identifiers.
- Notification settings and locally generated notifications.
- Local authentication prompts, if you use the app lock feature. Totals does not receive your raw fingerprint, face scan, or other biometric template; biometric verification is handled by your device operating system.
- Exported or imported backup files that you choose to create or restore.
- Optional local network access if you manually start the in-app local web dashboard or server.
- An on-device key pair used to identify your device for the shared-expenses feature and to encrypt payloads to other members of your shared groups.
- Per-group symmetric encryption keys used to encrypt expense, settlement, and activity data shared within each group.
- The display name, payment account details, and expense data you choose to share with members of a group you have joined.
- A Firebase Cloud Messaging device token, when shared-expense notifications are enabled, used to deliver doorbell pings.
- The recovery code and PIN you provide when setting up or unlocking the optional identity backup vault. The PIN is used only on-device to derive an encryption key and is never transmitted.
- Data Sync configuration you enter, such as destination names, server URLs, authentication type, and credentials, when you use the optional Data Sync feature.
- Telegram Backup configuration you enter or pair, including the bot token, Telegram bot and private-chat identifiers, backup schedule, and recovery key. The bot token and recovery key are stored using secure device storage.
- Precise latitude, longitude, accuracy, and capture time for new debit and credit transactions when you enable Spending Map.
- Custom place names you assign to mapped transaction locations.

## How We Use Data

- To detect and parse bank SMS messages into transactions.
- To display balances, transaction history, budgets, widgets, insights, and related finance features.
- To scan account-sharing QR codes and import account data locally.
- To verify payments when you manually use the verification feature.
- To download updated SMS parsing patterns and bank configuration files.
- To secure access to the app if you use device authentication or app lock.
- To export, import, or share data when you explicitly choose those actions.
- To synchronize shared-expense activity, group membership, approvals, and settlement updates between you and the other members of your shared groups using end-to-end encryption.
- To deliver doorbell push notifications that prompt the app to pull and decrypt new shared-expense activity locally.
- To store and retrieve an optional encrypted identity vault so that you can restore your shared-expense identity and group keys on a new device.
- To send the records and fields you select to the external server you configure when you enable the optional Data Sync feature.
- To encrypt, upload, list, download, and restore backups in the private Telegram bot chat you connect when you enable Telegram Backup.
- To display an on-device map of where new debit and credit transactions occurred and let you assign private custom names to mapped locations when you enable Spending Map.

## When Data Leaves Your Device

- Core SMS tracking: SMS contents used for normal transaction tracking stay on your device unless you explicitly create an export or enable Telegram Backup. Available original source messages linked to exported transactions are included in those backups.
- Your phone's own backup: If backup is switched on in your phone's settings, Android can include the data Totals stores on your device, with the original SMS messages Totals keeps, in the backup it saves to your Google account. Totals doesn't control this backup. You can turn it off in your phone's settings.
- Payment verification: If you use the payment verification feature, the data you submit may be transmitted over HTTPS to our verification service hosted at `sms-parsing-visualizer.vercel.app` to process your request.
- Configuration updates: When Totals downloads updated SMS parsing patterns or bank configuration files, it connects to our hosted configuration endpoints. The app may also perform basic connectivity checks to confirm internet access. These requests are used to download configuration, not to upload your SMS contents for normal tracking.
- Shared expenses (optional): If you create or join a shared expense group, the app exchanges encrypted payloads with the configured Totals Engine service over HTTPS. Each payload is encrypted on-device with a group symmetric key (for group-wide payloads) or with a one-to-one shared secret derived from device key pairs (for targeted payloads). The Totals Engine stores and relays the encrypted blobs and the public identifiers needed for delivery, such as the random group identifier and the sender and recipient device public keys. The Totals Engine cannot decrypt expense amounts, descriptions, member display names, or other group contents.
- Push notifications (optional): If you enable shared-expense notifications, the app registers a Firebase Cloud Messaging device token with the Totals Engine so the engine can wake the app when there is new activity. The push payload itself does not include expense content; the app pulls the encrypted payload over HTTPS and composes the notification text locally on your device.
- Identity backup vault (optional): If you turn on the identity backup feature, the app encrypts your shared-expense identity seed and your group keys on-device using a key derived from a PIN you choose and a random recovery code shown to you in the app. The encrypted blob is then uploaded to the Totals Engine, indexed only by an opaque identifier derived from the recovery code. The PIN is not transmitted, and the engine cannot derive it or decrypt the blob.
- Support and external links: If you open external links from the app, such as support pages, Telegram, or bank links, those services receive information according to their own privacy policies.
- Local network dashboard: If you manually start the optional local web dashboard or server, your financial data may be available to devices on the same local network using the URL shown in the app until you stop the server.
- Data Sync (optional, off by default): If you enable Data Sync and create one or more rules, Totals sends the records and fields you select to the destination URL you configure, using the authentication you provide. Depending on your rules this may include transaction amounts, references, dates, counterparties, balances, account numbers, bank identifiers, budgets, and any other fields you map. This is a one-way export controlled by you; Totals never pulls data back, and Totals cannot see, verify, or secure the destination, which is operated by you or a third party of your choosing.
- Telegram Backup (optional, off by default): If you enable and connect this advanced feature, Totals creates a full export that includes available original source SMS messages linked to transactions, retained failed-message diagnostics, and saved Spending Map coordinates and custom place names, then compresses and encrypts it on-device with AES-256-GCM. Totals sends only the encrypted file to the private Telegram bot chat you paired. An encrypted pinned index lets Totals list and retrieve those files. Telegram receives the ciphertext and service metadata such as bot and chat identifiers, file size, filename, and upload time under Telegram's own privacy terms. The recovery key is generated and kept on-device unless you choose to copy or save it, and is never included in the Telegram upload.
- Spending Map (optional, off by default): Saved transaction records, coordinates, and custom place names remain on your device unless you create a manual export or enable Telegram Backup; they are not uploaded to a Totals server. Manual exports include the saved location data for the transactions included in the export, and encrypted Telegram backups include all saved location data. Opening the map uses the Google Maps SDK to supply base-map content. Google may process your IP address, app and device information, the visible map area, and map interactions under the [Google Privacy Policy](https://policies.google.com/privacy) and [Google Maps Platform Terms](https://cloud.google.com/maps-platform/terms). Google may therefore be able to infer the area being viewed. No financial data leaves your device merely because you enable or use Spending Map: Totals does not send transaction amounts, balances, account numbers, payment references, SMS contents, notes, transaction categories, or other financial data to Google or any other service to make the feature work. Custom place names are not sent to Google either. Approximate Addis Ababa subcity names and supported Ethiopian city names come from bundled [Overture Maps](https://docs.overturemaps.org/attribution/) and [Addis Ababa Cadaster](https://eland.addiscadaster.gov.et/maps) data and are matched locally without runtime requests to either source.

## Sharing

- We do not sell your personal or financial data.
- We do not share SMS contents or SMS-derived transaction data with advertisers.
- Google Maps Platform receives the map request data described above as a service provider for Spending Map functionality. Neither Google nor any other map or place-data provider receives associated financial data from Spending Map. Totals does not send Google custom place names either.
- We may use hosting, content delivery, networking, security, or infrastructure providers to deliver the optional online features described above.
- We may disclose information if required by law, to protect users, or to prevent fraud, abuse, or security issues.

## Storage and Retention

- Most Totals data, including retained copies of original source SMS messages linked to transactions, is stored locally on your device until you delete the related transaction, clear app data, or uninstall the app.
- Data Sync settings (destinations and rules) are stored locally in the app database, and any credentials you enter are stored using secure device storage. A local outbox queue records which selected records are pending, sent, or failed. Disabling Data Sync and choosing to wipe its data deletes these settings, credentials, and the queue from your device.
- Spending Map coordinates and custom place names are stored locally until you delete the related transaction, use the map's Delete saved locations action, clear app data, or uninstall the app. Turning the feature off stops new captures but does not automatically delete existing location data.
- Exported backup files, including any original source SMS messages, precise transaction location coordinates, and custom place names they contain, remain wherever you save or share them.
- Telegram backup files and their encrypted index remain in the connected Telegram chat until you delete them there. Disconnecting the feature removes the local bot token, recovery key, and configuration but does not delete files already stored by Telegram.
- QR scan results are processed locally in the app.
- Payment verification submissions may be processed by the verification service and retained only for the period reasonably necessary to operate, secure, debug, and protect the service, or as required by law.
- Downloaded SMS pattern files and bank configuration files may be cached on your device for future use.
- Your shared-expense identity key pair, your per-group symmetric keys, and your locally cached copy of group activity are stored in app-private storage on your device. They are removed when you leave the group, clear app data, or uninstall the app.
- Encrypted payloads relayed by the Totals Engine on your behalf are stored on the server only as long as needed to deliver them to every intended recipient. Once a recipient acknowledges a payload, the engine removes its copy for that recipient.
- If you upload an encrypted identity vault blob, it remains stored on the Totals Engine, in encrypted form indexed by the opaque recovery code identifier, until you delete it from within the app or replace it with a new vault. Without the matching recovery code and PIN, the engine cannot recover the contents.

## Security

- We rely on your device operating system and application sandbox for local storage protection.
- In the current app implementation, online requests are sent over HTTPS.
- No method of storage or transmission is completely secure, and we cannot guarantee absolute security.

## Your Choices

- You can deny permissions, although some features may not work without them.
- You can avoid optional online features if you do not want to send verification data or download remote configuration updates.
- You can choose not to use the shared-expenses feature, or to leave a group at any time. Leaving a group removes its local data on your device and unregisters your device from that group on the Totals Engine.
- You can disable shared-expense push notifications from the in-app settings. This unregisters your Firebase Cloud Messaging token with the Totals Engine.
- You can choose not to set up an identity backup vault, or delete an existing vault from within the app.
- You can export or import your data using in-app tools.
- You can disable the Telegram Backup advanced option, change or stop its schedule, disconnect it locally, and delete its messages from Telegram. Keep a separate copy of the recovery key if you want to restore on another device.
- You can deny location permission, disable Spending Map at any time, or permanently delete saved locations from the Spending Map screen.
- You can clear local app data or uninstall the app to remove locally stored data.
- You can stop the optional local web dashboard or server at any time.

## Children

Totals is not directed to children.

## Changes to This Policy

We may update this Privacy Policy from time to time. When we do, we will update the effective date above and the in-app copy where appropriate.

## Contact

Detached

For privacy questions or requests, use one of the following support channels:

- https://t.me/totals_chat
