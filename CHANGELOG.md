# Changelog

## 0.8.1 - 2026-12-28

- The `.deb` also installs on Debian 12 and 13 and on Ubuntu 26.04. It asked for
  the Qt packages by their Ubuntu 24.04 names.

## 0.8.0 - 2026-12-28

- Linux releases include a Flatpak and an `.rpm` for Fedora and openSUSE next
  to the `.deb` and the AppImage. Software centers show Lucerne's real version;
  they said 0.6.0.
- The floating Typefaces, Styles and Lists palettes are Rigi palettes now. Drop
  one palette's title bar on another's to share a panel as tabs; palettes snap,
  dock into columns, collapse with a double-click, and keep their arrangement
  across launches.
- Share classic controls, window/palette chrome, the status bar, and live pickers
  through RigiUI. Preserve Lucerne's document targeting and formatting undo.
- Forced page breaks stay in place while you edit around them, and the
  formatting of an empty last paragraph survives a save.
- Pasting keeps the formatting Lucerne can represent and drops the rest, as one
  step to undo. It removes a list item's own marker and nothing that only looks
  like one.
- Linux: text has the same size on every screen, commands change only the
  selected text or image, and text flows around an image that moved to another
  page. A failed PDF export leaves the existing file alone, and typing right
  after a save counts as an unsaved change.
- Damaged documents with impossible sizes, duplicate entries or more than 2 GiB
  of content are refused instead of using up the memory. The file format
  description lists the limits.
- An alert says when the style library can't be saved, and an interrupted save
  can't damage a stationery file.
- On the Mac, Return and Space open the selected document in the welcome window
  and jump to the selected heading in the navigator.
- When GitHub's rate limit stops a Check for Updates, the alert says when to
  try again instead of showing a bare HTTP 403 (Updraft 0.2.0).
- Update checks move to the shared Updraft package. Lucerne now offers the
  disk image built for this Mac's architecture instead of whichever one was
  uploaded first, stamps downloads with the quarantine attribute so Gatekeeper
  evaluates them on first open, always checks that the downloaded file is the
  promised size, and keeps honouring "Skip This Version" across a retag. A
  Check Now click made while a background check is running is queued and
  reported rather than dropped. An unparseable installed version or release
  tag shows a "Couldn't compare versions" alert naming it (an unreadable
  installed version used to report "You're up to date"), the download-failure
  alert comes to the front, the daily check runs at 90% of the interval so a
  punctual timer no longer skips a day, and a failed download's temporary
  file is deleted.
- The AppImage now ships the notices of the libraries it bundles: each
  Ubuntu package's `copyright` file, the license texts they reference,
  `usr/share/doc/lucerne/Third-Party-Notices.txt` and `SOURCES.txt` with the
  exact source packages, plus the AppImage runtime's licenses. The Linux
  About box credits Qt under the GNU LGPL and the Help menu gains About Qt.

Earlier history lives in the commit log and the GitHub releases.
