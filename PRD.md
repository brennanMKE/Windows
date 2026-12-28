# Product Requirements Document: macOS Window List CLI

## Overview
A command-line tool for macOS that lists all visible windows with their process ID (PID), application name, and bundle identifier.

## Objectives
- Provide a lightweight, native macOS CLI tool for querying window information
- Enable automation and scripting around macOS window management
- No third-party dependencies except swift-argument-parser, for the command line

## Core Features

### Feature 1: List All Visible Windows
**Description:** Query the macOS window server and display all visible windows.

**Requirements:**
- Use CoreGraphics (`CGWindowListCopyWindowInfo`) to retrieve window list
- Display windows with the following information:
  - Window ID (CoreGraphics identifier)
  - Process ID (PID)
  - Bundle Identifier (e.g., `com.apple.Safari`)
  - Application Name (human-readable)
  - Window Title

**Output Format:**
Tab-separated columns:
```
WindowID    PID    BundleID              AppName    Title
12345       5521   com.apple.Safari      Safari     OpenAI
12346       6123   com.apple.Terminal    Terminal   bash
```

### Feature 2: Use Native macOS APIs
**Requirements:**
- CoreGraphics (Quartz Window Services) for window enumeration
- AppKit `NSRunningApplication` for PID-to-bundle-ID mapping
- No third-party dependency for window data

### Feature 3: JSON Output
**Requirements:**
- `--json` prints the same windows as a JSON array
- Each window also has its layer and bounds, when the window server reports them

### Feature 4: Filtering
**Requirements:**
- `--bundle-id` lists only windows owned by that bundle identifier
- `--app-name` lists only windows owned by that app name, ignoring case

## Technical Specifications

### Implementation Language
- Swift 6.2 or later, as a Swift package
- Built with `swift build`
- The `windows` target handles the command line; the `WindowKit` library reads, filters and formats the windows

### Dependencies
- Foundation, CoreGraphics and AppKit
- swift-argument-parser, used only by the `windows` target

### Error Handling
- Exit with error code 1 if window list retrieval or JSON encoding fails
- Handle missing bundle IDs gracefully (display `<none>`)
- Handle missing titles gracefully (display empty string)

### Performance Considerations
- Single-pass iteration through window list
- Minimal memory footprint
- Instantaneous query time

## Success Criteria
- [ ] Executable compiles without errors
- [ ] Runs without requiring elevated privileges (normal API usage)
- [ ] Lists all visible windows with complete information
- [ ] Handles edge cases (system windows, missing data)
- [ ] Output is easily parseable (tab-separated)

## Future Enhancements (Not in Initial Release)
- Sorting options (by app, by PID, etc.)
- Man page

## Constraints & Notes
- **Permissions:** Window title access may be restricted without Screen Recording permission
- **Compatibility:** macOS 26 or later, as `Package.swift` requires
- **Limitations:** Some system windows (Dock, WindowServer, Notification Center) may return `<none>` for bundle ID

## Deliverables
1. `Sources/Windows` and `Sources/WindowKit` - Source code
2. `windows` - Compiled executable
3. `README.md` - Build and usage instructions
