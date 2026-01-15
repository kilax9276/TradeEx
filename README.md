# TradeEx

TradeEx is an extended wrapper class built on top of the standard `CTrade` class in MQL5.  
It is designed to provide more reliable, flexible, and controllable trade execution by adding retry logic, position helpers, and full **virtual trading** support.

The library is intended for Expert Advisor developers who need robust trade handling, safer testing, and cleaner trading code.

## Key Features

- 📦 Inherits and extends the standard `CTrade` class
- 🔁 Automatic retry mechanism for failed trade operations based on `retcode`
- 🧠 Centralized trade error handling
- 🧪 Virtual trading mode (no real orders sent)
- 📊 Storage and analysis of virtual trades
- 🔔 Visual notifications for virtual trades:
  - `Print`
  - `Alert`
  - `SendNotification`
- 🧾 Unified data structure for last deal information
- ⚙️ Full support for symbols, order types, and magic numbers

## Purpose

TradeEx is designed to solve common problems in MQL5 trading systems:

- Increase robustness of trade execution in unstable market conditions
- Safely test and debug strategies without risking real funds
- Reduce boilerplate code around trade management
- Provide transparent tracking of both real and simulated trades

## Virtual Trading Mode

When virtual trading mode is enabled, TradeEx:

- Does **not** send real trade requests to the broker
- Simulates order opening and closing internally
- Stores all virtual trades in an internal container
- Calculates profit, volume, entry price, and exit price
- Optionally displays notifications for each virtual trade

This mode is especially useful for:
- Strategy debugging
- Paper trading
- Logic verification before live deployment
- A/B testing of entry and exit rules

## Architecture Overview

- `TradeEx` class inherits from `CTrade`
- `SLastDealInfo` structure stores last deal information
- Virtual trades are represented by a dedicated class and container
- Real and virtual trading share a unified interface and logic flow

## Compatibility

- Platform: MetaTrader 5
- Language: MQL5
- Dependency: Standard library `Trade.mqh`

## License

This project is licensed under the **Apache License, Version 2.0**.  
You may use, modify, and distribute this software in compliance with the License.

See the `LICENSE` file for full license text.

Copyright (c) 2026 Kolobov Aleksei
Telegram: @kilax9276
