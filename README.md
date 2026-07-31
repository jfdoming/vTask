# TaskHUD

TaskHUD is a native macOS menu-bar application that gives you a simple way to quickly view your active Vikunja tasks.

![TaskHUD showing a queue of Vikunja tasks](docs/taskhud-screenshot.jpg)

## Requirements

- macOS 14 or later
- A Vikunja API v2 server and API token

The token needs these minimum scopes:

- Tasks: `read_all`, `create`, `update`
- Projects: `read_all`

## Installation

At the moment, there is no release build, so you'll need to build your own binary. You can do this by opening the project in Xcode, then clicking "Product > Archive" and following the instructions to export a local binary.
