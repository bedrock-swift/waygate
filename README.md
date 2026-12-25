<div align="center">

# WayGate

A Swift library for Minecraft: Bedrock Edition networking.

[![Swift 6.1+](https://img.shields.io/badge/Swift-6.1%2B-orange?style=flat-square&logo=swift)](https://www.swift.org)
[![MIT license](https://img.shields.io/github/license/bedrock-swift/waygate?style=flat-square)](LICENSE)

<img src="assets/waygate.png" width="640" alt="An orange swift carrying an envelope toward a gate">

<a href="https://dsc.gg/bedrock-swift"><img src="https://bedrock-swift-discord.truetemm.workers.dev/discord.svg" width="320" alt="Bedrock Swift on Discord"></a>

</div>

## Overview

WayGate provides packet codecs and game sessions over [NetherNet](https://github.com/bedrock-swift/nethernet) and [RakNet](https://github.com/bedrock-swift/raknet). Use it to build Bedrock servers, proxies, and other networking tools.

Current server sessions target Bedrock **1.26.71** (protocol **2259**)
Versioned codecs accept `protocolVersion` to preserve older packet layouts

## Getting started

Add WayGate to your Swift package and use the `WayGate` product. Swift 6.1 or later is required.

```swift
.package(url: "https://github.com/bedrock-swift/waygate.git", branch: "main")
```

Create a login server with `BedrockLoginServer.multiplayer(keys:)` and pass your NetherNet connection stream to `login.handleConnections(on:handle:)`. The [NetherNet README](https://github.com/bedrock-swift/nethernet#http-signaling) covers HTTP signaling and authentication.

### RakNet relay

The demo listens on loopback and relays RakNet packets to a fixed upstream.

```sh
swift run waygate 19142 127.0.0.1 19132
```

## Development

```sh
swift test
```

See [Contributing](.github/CONTRIBUTING.md).
