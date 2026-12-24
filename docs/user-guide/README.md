# User guide for this fork

This fork of [xDrip4iOS](https://github.com/JohanDegraeve/xdripswift) adds more CGM sensors and more
features. These pages cover what the upstream documentation does not. For everything else (Dexcom,
Libre transmitters, follower modes, general settings) use the
[xDrip4iOS documentation](https://xdrip4ios.readthedocs.io/en/latest/).

| Page | What it answers |
| --- | --- |
| [Install and update](install.md) | How to build this fork, what differs from the upstream instructions, how to keep your data |
| [Sensors](sensors.md) | How to add each sensor this fork supports and what to expect from it |
| [Features](features.md) | Where each extra feature is in the app and how to turn it on |

## Before you rely on it

This app is experimental and is not a medical device. Much of what this fork adds has been checked
only by the automated build and its tests, not on real hardware; the pages say so where that is the
case. Compare readings with a blood glucose meter and do not dose insulin on a value you have not
checked.
