# Next sensor

Wear the new sensor before the current one ends, connect it next to it, and switch without a gap.
It works with Sibionics (GS3 China and GS1 Pro included), iCan, AiDex, Anytime, MQ, Ottai, CareSens Air and Accu-Chek SmartGuide in
**Master** mode. Libre, Dexcom and the transmitters for them cannot be the next sensor, but they can be
the current one.

**Never tried with two real sensors.** The rules and the relay are tested; the Bluetooth part and the
screens have only been through the compiler in CI.

## Use it

1. While the current sensor is running, open **Devices**, tap **+** and add the new sensor. With a
   sensor already connected, only the sensors that can wait next to it are offered. A sensor that is
   already in the list has the button **Connect as next sensor**.
2. The new sensor's screen shows **Next sensor**: its newest reading and how far it is from the
   current one.
3. Switch with **Switch to this sensor now**, or turn on **Switch when the current one ends**.

The next sensor gives no alarms, no uploads and nothing on the chart until the switch. Its readings of
the last 24 hours are kept aside.

At the switch the current sensor session ends, the next sensor becomes the CGM and the old one is
disconnected (a pending Sibionics 2 reset reminder of the old one is cancelled). The new session starts on the date the sensor reports (else its first kept reading), and the
kept readings newer than the last stored reading fill the time in between.

**Disconnect** on the next sensor's screen drops it and its kept readings. The current sensor is not
touched.

## Automatic switch

Off until you turn it on. With it on, the switch happens when

- the current sensor's life is over (start date + the sensor's maximum days), or the current sensor says
  it stopped, and
- the next sensor gave a reading in the last 15 minutes and is not past its own life.

Dexcom and Libre keep reading for some hours after their end: while they still do, the switch waits, for
12 hours at most. A sensor whose maximum days are not known is never switched away from. Stopping the
sensor yourself does not trigger the switch.

The switch is checked when the next sensor delivers a reading, so it can lag by one reading. It is
announced with a notification.

## Behind it

The idea follows JugglucoNG's sensor handover (`SensorHandoverState`). xDrip4iOS has one CGM and one
sensor session, so the next sensor is not a second source:

- `NextSensorState`, `NextSensorPolicy` and `NextSensorTakeover` in
  `BluetoothPeripheralManaging.swift` hold the rules; `NextSensorStore` keeps one next sensor in
  `Application Support/next-sensor.json`. Its entry keeps `shouldconnect = false`, so everything that
  asks for the active CGM leaves it out. No Core Data change.
- Its driver gets `NextSensorRelay` as its CGM delegate (`BluetoothPeripheralManager.swift`). Before the
  switch the relay keeps readings and the session start and drops everything else; afterwards it forwards,
  because a driver cannot change its delegate.
- The switch is `RootApplicationCoordinator.switchToNextSensorIfDue`: it promotes the entry, stops the old
  session, starts the new one and feeds the kept readings through the normal glucose path. The driver's
  own announcement of the session is recognised afterwards, so it does not start twice.
- Of the Sibionics extras, the uncertainty ribbon is not recorded for the next sensor and its skin
  temperature does not show in Statistics until it is the current one.

Not ported: more than one waiting sensor, and choosing which of several running sensors is shown.
