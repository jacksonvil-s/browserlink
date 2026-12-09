# Version 2.0.0

**New features:**
- BrowserLink is now a regular Dock app
    - No more menu bar icon
    - Real menu bar with File, Edit, Page, View, Window and Help
    - Dock menu: open a link, open the clipboard link, recent links, launch at login and updates
    - A Dock badge shows when an update is available
- New Home window
    - Shows whether BrowserLink is your default browser
    - Open a link or reopen a recent one
    - Shows when an update is ready to install
- Guided setup wizards
    - Safety, Chooser look, Links and sites, and Quick Preview and updates
    - Each has a live preview, and nothing is saved until the last step
    - Reopen any wizard from Settings under Guided Setup
- Quick Preview now has its own menu commands
    - Back, forward, reload, find, zoom, JavaScript toggle and copy address
    - Menu items follow the frontmost preview window

**Changed:**
- Simpler link rules
    - The chooser always opens, unless you have remembered that site
    - Any serious or warning finding always shows the chooser, even for a remembered site
    - Advisories are only a notice and never block a remembered site
    - Quick Preview is recommended for warned links
    - Scripts start off only for serious warnings
- Onboarding rebuilt
    - New "How BrowserLink works" page
    - The long settings page is now a Customize step with one card per wizard
    - The update choice moved into the Quick Preview and updates wizard
- Redesigned interface
    - Shared cards, icon tiles, spacing and type scale across the whole app
    - Native macOS look, with Liquid Glass on macOS 26 and later
    - Larger Home header, roomier chooser rows and a nicer About page
- "Preferences" is now "Settings" everywhere
- Windows now come to the front the same way everywhere, and minimised windows are restored

**Removed:**
- The ⌥ key override for the chooser
- App mode (preview only, chooser only or both): Quick Preview and your browsers are always offered
- "Pause Remembered Sites"
- The menu bar icon and its menu

**Fixed:**
- The Settings text for the browser list no longer mentions a switch that doesn't exist
