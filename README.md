# Server Check Plasmoid

A KDE Plasma widget that lets you monitor the connectivity status of your local and remote servers at a glance.

## Features

- Modern KDE Plasma 6 UI
- Customizable refresh intervals
- Add, remove, and configure servers
- Service discovery via HTTP and Netcat
- Real-time connectivity monitoring to quickly detect when services go offline

## Installation

Two ways to install **Server Check**:

### 1) Install through Plasma

1. Right-click your desktop or panel.
2. Select **Add or Manage Widgets**.
3. Search for **Server Check**.
4. Click **Install**.

### 2) Manual Installation

1. Visit the [Server Check page on KDE Store](https://store.kde.org/p/2383217/).
2. Download the `Server-status-checker.plasmoid` package.
3. Open a terminal in your download directory.
4. Run the following command:

   ```bash
   kpackagetool6 --type Plasma/Applet --install Server-status-checker.plasmoid

## Screenshots

<img width="818" height="675" alt="Screenshot_20261201_222618" src="https://github.com/user-attachments/assets/9622d993-276c-4bb3-bcb4-ba2acb991412" />

<img width="887" height="1321" alt="Server Check configuration" src="https://github.com/user-attachments/assets/732b8bcf-49f8-4963-be65-68529783faf0" />

## License

View <a href="./LICENSE">LICENSE</a> (MIT)
