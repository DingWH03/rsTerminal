# Keyboard Shortcuts

Shortcuts are scoped by context and checked in order: global shortcuts first,
then the active workspace scope. **Settings → Shortcuts** lets you view, edit,
disable (clear chord), reset individual or all shortcuts; overrides are saved
in `prefs.json`. Automatic key-repeat is consumed without retriggering.

On macOS/iOS (unsupported) the `Ctrl` key is used by default; custom bindings
can use `Meta`/`Cmd` in the shortcut editor.

## Global

| Action | Default |
|--------|---------|
| Open settings | `Ctrl+,` |
| New local terminal | `Ctrl+Shift+T` |
| Toggle task switcher | `Ctrl+Shift+P` |
| Next session | `Ctrl+Tab` or `Ctrl+PageDown` |
| Previous session | `Ctrl+Shift+Tab` or `Ctrl+PageUp` |
| Toggle sidebar | `Ctrl+Shift+B` |
| Toggle terminal fullscreen | `F11` |

## Terminal

| Action | Default |
|--------|---------|
| Copy selection | `Ctrl+Shift+C` |
| Paste | `Ctrl+Shift+V` |
| Select all | `Ctrl+Shift+A` |
| Search terminal | `Ctrl+Shift+F` |
| Next / previous search match | `F3` / `Shift+F3` (search bar open) |
| Scroll terminal up / down one page | `Shift+PageUp` / `Shift+PageDown` |
| Zoom in | `Ctrl+=` or `Ctrl+Shift+=` |
| Zoom out | `Ctrl+-` |
| Reset zoom | `Ctrl+0` |

On-screen keyboard toggle and terminal search controls are also available in
the terminal UI. OSC 8 link activation and clipboard requests may show a
confirmation dialog. Paste with multiple lines or large text may prompt for
confirmation. Copy and paste confirmations can be turned off separately under
Settings → Terminal → Terminal behavior.

## Built-in text editor

| Action | Default |
|--------|---------|
| Save current file | `Ctrl+S` |
| Save all | `Ctrl+Shift+S` |
| Close current file | `Ctrl+W` |
| Close all | `Ctrl+Shift+W` |
| Open search sidebar | `Ctrl+F` |
| Find next / previous | `F3` / `Shift+F3` |

## File manager

| Action | Default |
|--------|---------|
| Copy files | `Ctrl+C` |
| Cut files | `Ctrl+X` |
| Paste files | `Ctrl+V` |
| Select all | `Ctrl+A` |
| Search / filter | `Ctrl+F` |
| Edit path | `Ctrl+L` |
| Toggle hidden files | `Ctrl+H` |
| New folder | `Ctrl+Shift+N` |
| Rename | `F2` |
| Delete | `Delete` |
| Refresh | `F5` |
| Parent folder | `Backspace` or `Alt+Up` |
| Open selected item | `Enter` |
| Clear selection / search | `Escape` |

Shortcut defaults are defined in `flutter/lib/src/app/app_shortcuts.dart`; the
settings page remains the source of truth for the current effective bindings.
