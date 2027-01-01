import Foundation

class Texts_BluetoothPeripheralView {
    
    static private let filename = "BluetoothPeripheralView"

    // next sensor (docs/next-sensor.md)
    static let nextSensorSectionTitle = NSLocalizedString("nextSensor.sectionTitle", tableName: filename, bundle: .main, value: "Next sensor", comment: "Section of the sensor that waits next to the current one")
    static let nextSensorLatestReading = NSLocalizedString("nextSensor.latestReading", tableName: filename, bundle: .main, value: "Latest reading", comment: "Newest reading of the next sensor")
    static let nextSensorWaiting = NSLocalizedString("nextSensor.waiting", tableName: filename, bundle: .main, value: "Waiting for readings", comment: "The next sensor has not delivered a reading yet")
    static let nextSensorDifference = NSLocalizedString("nextSensor.difference", tableName: filename, bundle: .main, value: "Difference from current", comment: "Next sensor's value minus the current sensor's")
    static let nextSensorSwitchAutomatically = NSLocalizedString("nextSensor.switchAutomatically", tableName: filename, bundle: .main, value: "Switch when the current one ends", comment: "Toggle of the automatic switch to the next sensor")
    static let nextSensorSwitchNow = NSLocalizedString("nextSensor.switchNow", tableName: filename, bundle: .main, value: "Switch to this sensor now", comment: "Action that makes the next sensor the current one")
    static let nextSensorSwitchButton = NSLocalizedString("nextSensor.switchButton", tableName: filename, bundle: .main, value: "Switch", comment: "Confirms the switch to the next sensor")
    static let nextSensorSwitchConfirm = NSLocalizedString("nextSensor.switchConfirm", tableName: filename, bundle: .main, value: "The current sensor's session ends and this sensor takes over, with its readings since the last one.", comment: "Explains the switch before it happens")
    static let nextSensorFooter = NSLocalizedString("nextSensor.footer", tableName: filename, bundle: .main, value: "Its readings are kept aside until the switch, then fill the gap.", comment: "Footer of the next sensor section")
    static let nextSensorConnect = NSLocalizedString("nextSensor.connect", tableName: filename, bundle: .main, value: "Connect as next sensor", comment: "Connect button while another CGM is active")
    static let nextSensorConnectFooter = NSLocalizedString("nextSensor.connectFooter", tableName: filename, bundle: .main, value: "Connects next to your current sensor and takes over later.", comment: "Footer while this sensor can become the next one")
    static let nextSensorConfirmDisconnect = NSLocalizedString("nextSensor.confirmDisconnect", tableName: filename, bundle: .main, value: "Disconnect the next sensor? The readings kept from it are removed.", comment: "Confirms disconnecting the next sensor")
    static let nextSensorSwitchedTitle = NSLocalizedString("nextSensor.switchedTitle", tableName: filename, bundle: .main, value: "Switched to the next sensor", comment: "Notification after the automatic switch")
    static let nextSensorSwitchedMessage = NSLocalizedString("nextSensor.switchedMessage", tableName: filename, bundle: .main, value: "%@ is now your sensor.", comment: "Notification after the automatic switch, the argument is the sensor's name")

    static let sibionics1SensitivityTitle = NSLocalizedString("sibionics1.sensitivityTitle", tableName: filename, bundle: .main, value: "Factory sensitivity", comment: "Sibionics 1 factory sensitivity row")
    static let sibionics1LabelScannerTitle = NSLocalizedString("sibionics1.labelScannerTitle", tableName: filename, bundle: .main, value: "Scan sensor label", comment: "Title of the Sibionics 1 label scanner")
    static let sibionics1LabelScannerGuidance = NSLocalizedString("sibionics1.labelScannerGuidance", tableName: filename, bundle: .main, value: "Point the camera at the code on the sensor package", comment: "Guidance shown while scanning a Sibionics 1 label")
    static let sibionics1LabelIsSibionics2 = NSLocalizedString("sibionics1.labelIsSibionics2", tableName: filename, bundle: .main, value: "This is a Sibionics 2 label. Add the sensor as Sibionics 2.", comment: "A Sibionics 2 label was scanned for a Sibionics 1 sensor")
    static let sibionics2LabelScanTitle = NSLocalizedString("sibionics2.labelScanTitle", tableName: filename, bundle: .main, value: "Scan sensor label", comment: "Optional scan of the Sibionics 2 label instead of typing the probe code")
    static let sibionics2LabelIsSibionics1 = NSLocalizedString("sibionics2.labelIsSibionics1", tableName: filename, bundle: .main, value: "This is a Sibionics 1 label. Add the sensor as Sibionics 1.", comment: "A Sibionics 1 label was scanned for a Sibionics 2 sensor")
    static let sibionics2LabelHasNoFactoryCode = NSLocalizedString("sibionics2.labelHasNoFactoryCode", tableName: filename, bundle: .main, value: "This label carries no factory code. The sensor name is used instead.", comment: "A Sibionics 2 label without a decodable factory code was scanned")
    static let sibionics1LabelRemove = NSLocalizedString("sibionics1.labelRemove", tableName: filename, bundle: .main, value: "Remove scanned label code", comment: "Removes the short code read from a Sibionics 1 label")
    static let sibionics1SensitivityFallback = NSLocalizedString("sibionics1.sensitivityFallback", tableName: filename, bundle: .main, value: "sensor type default", comment: "Sibionics 1 sensitivity comes from JugglucoNG's fallback code for the sensor type")
    static let sibionics1DiscoveryTitle = NSLocalizedString("sibionics1.discoveryTitle", tableName: filename, bundle: .main, value: "Nearby Sibionics 1 sensors", comment: "Sibionics 1 sensor settings")
    static let sibionics1DiscoveryEmpty = NSLocalizedString("sibionics1.discoveryEmpty", tableName: filename, bundle: .main, value: "Searching for Sibionics 1 sensors…", comment: "Sibionics 1 sensor settings")
    static let sibionics1SettingsTitle = NSLocalizedString("sibionics1.settingsTitle", tableName: filename, bundle: .main, value: "Sibionics 1 settings", comment: "Sibionics 1 sensor settings")

    static let sibionics2DiscoveryTitle = NSLocalizedString("sibionics2.discoveryTitle", tableName: filename, bundle: .main, value: "Nearby Sibionics 2 sensors", comment: "Heading for nearby Sibionics 2 scan results")
    static let sibionics2DiscoveryFooter = NSLocalizedString("sibionics2.discoveryFooter", tableName: filename, bundle: .main, value: "Keep this screen open and select your sensor when it appears.", comment: "Instructions for selecting a discovered Sibionics 2 sensor")
    static let sibionics2DiscoveryEmpty = NSLocalizedString("sibionics2.discoveryEmpty", tableName: filename, bundle: .main, value: "Searching for Sibionics 2 sensors…", comment: "Shown while no Sibionics 2 devices have appeared yet")
    static let sibionics2DiscoveryNoMatches = NSLocalizedString("sibionics2.discoveryNoMatches", tableName: filename, bundle: .main, value: "No matching sensors", comment: "Shown when a search filters all Sibionics 2 scan results")
    static let sibionics2DiscoverySearch = NSLocalizedString("sibionics2.discoverySearch", tableName: filename, bundle: .main, value: "Search sensors", comment: "Search prompt for Sibionics 2 scan results")
    static let discoveryTitleFormat = NSLocalizedString("discovery.titleFormat", tableName: filename, bundle: .main, value: "Nearby %@ sensors", comment: "Heading of the list of nearby sensors of one kind while adding a device, the argument is the product name (iCan, AiDex, ...)")
    static let discoveryEmptyFormat = NSLocalizedString("discovery.emptyFormat", tableName: filename, bundle: .main, value: "Searching for %@ sensors…", comment: "Shown while no sensor of this kind has appeared in the list of nearby sensors yet, the argument is the product name")
    static let sibionics2ConnectionTitle = NSLocalizedString("sibionics2.connectionTitle", tableName: filename, bundle: .main, value: "Sensor connection", comment: "Section heading for Sibionics 2 connection settings")
    static let sibionicsGS3Title = NSLocalizedString("sibionics.gs3Title", tableName: filename, bundle: .main, value: "GS3 sensor", comment: "Sibionics 1 device screen: the sensor is a Sibionics GS3")
    static let sibionicsGlucoseModelTitle = NSLocalizedString("sibionics.glucoseModelTitle", tableName: filename, bundle: .main, value: "Glucose model", comment: "Selector of the algorithm that turns the Sibionics signal into glucose")
    static let sibionicsGlucoseModelStock = NSLocalizedString("sibionics.glucoseModelStock", tableName: filename, bundle: .main, value: "Stock (default)", comment: "The manufacturer's Sibionics algorithm")
    static let sibionicsGlucoseModelAdaptiveV1 = NSLocalizedString("sibionics.glucoseModelAdaptiveV1", tableName: filename, bundle: .main, value: "Adaptive V1 (experimental)", comment: "JugglucoNG's Adaptive V1 Sibionics glucose model")
    static let sibionicsGlucoseModelBalanced = NSLocalizedString("sibionics.glucoseModelBalanced", tableName: filename, bundle: .main, value: "Balanced (experimental)", comment: "JugglucoNG's Balanced Sibionics glucose model")
    static let sibionicsGlucoseModelResponsive = NSLocalizedString("sibionics.glucoseModelResponsive", tableName: filename, bundle: .main, value: "Responsive (experimental)", comment: "JugglucoNG's Responsive Sibionics glucose model")
    static let sibionicsGlucoseModelAdaptiveV2 = NSLocalizedString("sibionics.glucoseModelAdaptiveV2", tableName: filename, bundle: .main, value: "Adaptive V2 (experimental)", comment: "JugglucoNG's Adaptive V2 glucose model")
    static let sibionicsGlucoseModelFooter = NSLocalizedString("sibionics.glucoseModelFooter", tableName: filename, bundle: .main, value: "Stock is the manufacturer's algorithm. Balanced smooths small steps, Responsive leans a little ahead of a trend, Adaptive V1 follows the sensor's own signal and Adaptive V2 is an experimental estimator. Changing the model recalculates the sensor's history. Compare with a meter before relying on it.", comment: "Explains the Sibionics glucose models")
    static let sibionicsManualSensitivityTitle = NSLocalizedString("sibionics.manualSensitivityTitle", tableName: filename, bundle: .main, value: "Manual sensitivity", comment: "Sibionics factory sensitivity entered by hand")
    static let sibionicsManualSensitivityOff = NSLocalizedString("sibionics.manualSensitivityOff", tableName: filename, bundle: .main, value: "Off", comment: "No manual Sibionics sensitivity")
    static let sibionicsManualSensitivityMessage = NSLocalizedString("sibionics.manualSensitivityMessage", tableName: filename, bundle: .main, value: "A value from 0.8 to 2.5 overrides the probe code, label and sensor name, and history is recalculated with it. Leave empty to use the codes again.", comment: "Explains the manual Sibionics sensitivity")
    static let sibionicsReadingAgeTitle = NSLocalizedString("sibionics.readingAgeTitle", tableName: filename, bundle: .main, value: "Last reading", comment: "Age of the latest Sibionics sensor sample")
    static let sibionicsReadingAgeWaiting = NSLocalizedString("sibionics.readingAgeWaiting", tableName: filename, bundle: .main, value: "Waiting for reading", comment: "Shown before a Sibionics sensor sample is stored")
    static let sibionicsReadingAgeSecondsFormat = NSLocalizedString("sibionics.readingAgeSecondsFormat", tableName: filename, bundle: .main, value: "%d sec ago", comment: "Elapsed seconds since the last Sibionics sample")
    static let sibionicsReadingAgeMinutesFormat = NSLocalizedString("sibionics.readingAgeMinutesFormat", tableName: filename, bundle: .main, value: "%d min ago", comment: "Elapsed whole minutes since the last Sibionics sample")
    static let sibionics1SensorLifeTitle = NSLocalizedString("sibionics1.sensorLifeTitle", tableName: filename, bundle: .main, value: "Sensor life", comment: "Sibionics 1 sensor lifetime row")
    static let sibionicsGS3SensorLifeDetail = NSLocalizedString("sibionics.gs3SensorLifeDetail", tableName: filename, bundle: .main, value: "14 days, extended automatically to 15 d 12 h", comment: "Sibionics GS3 official lifetime and the JugglucoNG extension")
    static let sibionics1SensorLifeDetail = NSLocalizedString("sibionics1.sensorLifeDetail", tableName: filename, bundle: .main, value: "14 days, extended automatically to 23 d 19 h", comment: "Sibionics 1 official lifetime and the automatic JugglucoNG extension")
    static let sibionics2BluetoothAddressTitle = NSLocalizedString("sibionics2.bluetoothAddressTitle", tableName: filename, bundle: .main, value: "Bluetooth address", comment: "Optional BLE MAC address carried in the Sibionics authentication command")
    static let sibionics2BluetoothAddressFooter = NSLocalizedString("sibionics2.bluetoothAddressFooter", tableName: filename, bundle: .main, value: "If the sensor acknowledges the connection but sends no readings, enter its Bluetooth MAC address from a trusted Android device log. iOS does not expose this address. Leave blank for the automatic fallback.", comment: "Why and where to enter an optional Sibionics BLE address")
    static let sibionics2BluetoothAddressAutomatic = NSLocalizedString("sibionics2.bluetoothAddressAutomatic", tableName: filename, bundle: .main, value: "not detected; enter manually", comment: "Private Bluetooth address selectors did not provide a MAC")
    static let sibionics2BluetoothAddressInvalid = NSLocalizedString("sibionics2.bluetoothAddressInvalid", tableName: filename, bundle: .main, value: "Enter six hexadecimal pairs separated by colons.", comment: "Validation message for a Sibionics BLE address")
    static let sibionics2DetectedBluetoothAddress = NSLocalizedString("sibionics2.bluetoothAddressDetected", tableName: filename, bundle: .main, value: "detected automatically", comment: "Indicates the Sibionics MAC was detected from the sensor and confirmed by readings")
    static let sibionics2ProbeCodeTitle = NSLocalizedString("sibionics2.probeCodeTitle", tableName: filename, bundle: .main, value: "Sensor QR code", comment: "Input for the full Sibionics probe code used to decode factory sensitivity")
    static let sibionics2SettingsTitle = NSLocalizedString("sibionics2.settingsTitle", tableName: filename, bundle: .main, value: "Sibionics 2 settings", comment: "Section heading for Sibionics 2 sensor-specific settings")
    static let sibionics2SettingsFooter = NSLocalizedString("sibionics2.settingsFooter", tableName: filename, bundle: .main, value: "With automatic reset off, the sensor is still reset four hours before day 23.", comment: "Summary of Sibionics 2 calibration and reset controls")
    static let sibionics2ProbeCodeFooter = NSLocalizedString("sibionics2.probeCodeFooter", tableName: filename, bundle: .main, value: "Enter the 14-character probe code from the sensor QR label. The stock JugglucoNG algorithm decodes its factory sensitivity automatically. Leave empty to use the sensor advertisement fallback.", comment: "Instructions for providing a full Sibionics QR probe code")
    static let sibionics2ProbeCodeAutomatic = NSLocalizedString("sibionics2.probeCodeAutomatic", tableName: filename, bundle: .main, value: "automatic from Bluetooth name", comment: "No full Sibionics probe QR code was supplied")
    static let sibionics2ProbeCodeInvalid = NSLocalizedString("sibionics2.probeCodeInvalid", tableName: filename, bundle: .main, value: "Enter a valid 14-character sensor probe code.", comment: "Validation message for an invalid Sibionics sensor probe code")
    static let sibionicsDeviceInfoTitle = NSLocalizedString("sibionics.deviceInfoTitle", tableName: filename, bundle: .main, value: "Sensor information", comment: "Sibionics device screen, sensor information")
    static let sibionicsBattery = NSLocalizedString("sibionics.battery", tableName: filename, bundle: .main, value: "Sensor battery", comment: "Sibionics device screen, sensor information")
    static let sibionicsLastLinkProblem = NSLocalizedString("sibionics.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "Sibionics device screen, link status")
    static let sibionicsNoLinkProblem = NSLocalizedString("sibionics.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "Sibionics device screen, link status")
    static let sibionicsProblemLinkLost = NSLocalizedString("sibionics.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "Sibionics device screen, link status")
    static let sibionicsProblemNoReadings = NSLocalizedString("sibionics.problemNoReadings", tableName: filename, bundle: .main, value: "No readings while connected", comment: "Sibionics device screen, link status")
    static let sibionicsProblemNotResponding = NSLocalizedString("sibionics.problemNotResponding", tableName: filename, bundle: .main, value: "Sensor not responding", comment: "Sibionics device screen, link status")
    static let sibionicsProblemAddressRefused = NSLocalizedString("sibionics.problemAddressRefused", tableName: filename, bundle: .main, value: "Sensor refused every address", comment: "Sibionics device screen, link status")
    static let sibionicsProblemAuthentication = NSLocalizedString("sibionics.problemAuthentication", tableName: filename, bundle: .main, value: "Authentication failed", comment: "Sibionics device screen, link status")
    static let sibionicsNotReported = NSLocalizedString("sibionics.notReported", tableName: filename, bundle: .main, value: "Not reported yet", comment: "Sibionics device screen, sensor information")
    static let sibionicsSkinTemperature = NSLocalizedString("sibionics.skinTemperature", tableName: filename, bundle: .main, value: "Skin temperature", comment: "Sibionics device screen, the temperature the sensor last reported")
    static let sibionicsModel = NSLocalizedString("sibionics.model", tableName: filename, bundle: .main, value: "Model", comment: "Sibionics device screen, sensor information")
    static let sibionicsFirmware = NSLocalizedString("sibionics.firmware", tableName: filename, bundle: .main, value: "Firmware", comment: "Sibionics device screen, sensor information")
    static let sibionicsHardware = NSLocalizedString("sibionics.hardware", tableName: filename, bundle: .main, value: "Hardware", comment: "Sibionics device screen, sensor information")
    static let sibionicsSoftware = NSLocalizedString("sibionics.software", tableName: filename, bundle: .main, value: "Software", comment: "Sibionics device screen, sensor information")
    static let sibionicsManufacturer = NSLocalizedString("sibionics.manufacturer", tableName: filename, bundle: .main, value: "Manufacturer", comment: "Sibionics device screen, sensor information")
    static let sibionicsProtocol = NSLocalizedString("sibionics.protocol", tableName: filename, bundle: .main, value: "Protocol", comment: "Sibionics device screen, sensor information")
    static let sibionicsProtocolV120 = NSLocalizedString("sibionics.protocolV120", tableName: filename, bundle: .main, value: "V120 (encrypted)", comment: "Sibionics device screen, sensor information")
    static let sibionicsProtocolChinese = NSLocalizedString("sibionics.protocolChinese", tableName: filename, bundle: .main, value: "AA55 (Chinese)", comment: "Sibionics device screen, sensor information")
    static let sibionicsKeyGroup = NSLocalizedString("sibionics.keyGroup", tableName: filename, bundle: .main, value: "Key group", comment: "Sibionics device screen, sensor information")
    static let sibionicsLogTitle = NSLocalizedString("sibionics.logTitle", tableName: filename, bundle: .main, value: "Connection log", comment: "Sibionics device screen, connection log")
    static let sibionicsLogCopy = NSLocalizedString("sibionics.logCopy", tableName: filename, bundle: .main, value: "Copy log", comment: "Sibionics device screen, connection log")
    static let sibionicsLogCopied = NSLocalizedString("sibionics.logCopied", tableName: filename, bundle: .main, value: "Copied", comment: "Sibionics device screen, connection log")
    static let sibionicsLogEmpty = NSLocalizedString("sibionics.logEmpty", tableName: filename, bundle: .main, value: "No events yet", comment: "Sibionics device screen, connection log")
    static let sibionics2CalibrationTitle = NSLocalizedString("sibionics2.calibrationTitle", tableName: filename, bundle: .main, value: "Calibration method", comment: "Calibration algorithm selector for Sibionics 2")
    static let sibionics2CalibrationFooter = NSLocalizedString("sibionics2.calibrationFooter", tableName: filename, bundle: .main, value: "All methods work on top of the stock Sibionics correction. xDrip+ uses xDrip's weighted calibration. Weighted regression is the default.", comment: "Explains the Sibionics calibration methods")
    static let sibionics2CalibrationXDripPlus = NSLocalizedString("sibionics2.calibrationXdripPlus", tableName: filename, bundle: .main, value: "xDrip+", comment: "xDrip calibration strategy")
    static let sibionics2CalibrationJugglucoNG = NSLocalizedString("sibionics2.calibrationJugglucoNG", tableName: filename, bundle: .main, value: "Weighted regression (default)", comment: "JugglucoNG sane weighted OLS calibration, its default")
    static let sibionics2CalibrationJugglucoMedianSlope = NSLocalizedString("sibionics2.calibrationJugglucoMedianSlope", tableName: filename, bundle: .main, value: "Median slope", comment: "JugglucoNG Theil-Sen median slope calibration")
    static let sibionics2CalibrationJugglucoRobust = NSLocalizedString("sibionics2.calibrationJugglucoRobust", tableName: filename, bundle: .main, value: "Robust regression", comment: "JugglucoNG time-weighted robust regression calibration")
    static let sibionics2CalibrationJugglucoElastic = NSLocalizedString("sibionics2.calibrationJugglucoElastic", tableName: filename, bundle: .main, value: "Elastic interpolation", comment: "JugglucoNG elastic time-weighted interpolation calibration")
    static let sibionics2CalibrationJugglucoEnsemble = NSLocalizedString("sibionics2.calibrationJugglucoEnsemble", tableName: filename, bundle: .main, value: "Adaptive ensemble", comment: "JugglucoNG adaptive ensemble calibration")
    static let sibionics2CalibrationWeightingTitle = NSLocalizedString("sibionics2.calibrationWeightingTitle", tableName: filename, bundle: .main, value: "Calibration weighting", comment: "JugglucoNG calibration weight profile setting")
    static let sibionics2CalibrationWeightingFooter = NSLocalizedString("sibionics2.calibrationWeightingFooter", tableName: filename, bundle: .main, value: "How quickly older fingersticks lose influence. Fresh follows the latest fingersticks (default); Stable keeps older ones longer.", comment: "Explains the JugglucoNG calibration weight profile")
    static let sibionics2CalibrationWeightingFresh = NSLocalizedString("sibionics2.calibrationWeightingFresh", tableName: filename, bundle: .main, value: "Fresh", comment: "JugglucoNG calibration weight profile")
    static let sibionics2CalibrationWeightingBalanced = NSLocalizedString("sibionics2.calibrationWeightingBalanced", tableName: filename, bundle: .main, value: "Balanced", comment: "JugglucoNG calibration weight profile")
    static let sibionics2CalibrationWeightingStable = NSLocalizedString("sibionics2.calibrationWeightingStable", tableName: filename, bundle: .main, value: "Stable", comment: "JugglucoNG calibration weight profile")
    static let sibionics2AutoResetTitle = NSLocalizedString("sibionics2.autoResetTitle", tableName: filename, bundle: .main, value: "Automatic sensor reset", comment: "Toggle automatic reset for Sibionics 2")
    static let sibionics2ResetTitle = NSLocalizedString("sibionics2.resetTitle", tableName: filename, bundle: .main, value: "Reset sensor", comment: "Manual Sibionics reset action")
    static let sibionics2ResetReminderTitle = NSLocalizedString("sibionics2.resetReminderTitle", tableName: filename, bundle: .main, value: "Sibionics 2 reset coming up", comment: "Title of the Sibionics 2 reset reminder notification")
    static let sibionics2ResetReminderText = NSLocalizedString("sibionics2.resetReminderText", tableName: filename, bundle: .main, value: "The sensor reaches its reset point in about %d hours. Reset it in time to keep it running.", comment: "Body of the Sibionics 2 reset reminder notification, %d = hours")
    static let sibionics2ResetReminderPostpone = NSLocalizedString("sibionics2.resetReminderPostpone", tableName: filename, bundle: .main, value: "Postpone 2 hours", comment: "Action of the Sibionics 2 reset reminder notification")
    static let sibionics2ResetConfirmTitle = NSLocalizedString("sibionics2.resetConfirmTitle", tableName: filename, bundle: .main, value: "Reset sensor?", comment: "Confirmation title before resetting a Sibionics sensor")
    static let sibionics2ResetConfirmMessage = NSLocalizedString("sibionics2.resetConfirmMessage", tableName: filename, bundle: .main, value: "This sends a reset command to the sensor. Continue only if you intend to start a new sensor session.", comment: "Confirmation message before resetting Sibionics 2")
    static let notConnected = NSLocalizedString("notConnected", tableName: filename, bundle: .main, value: "Not Connected", comment: "Sensor start time when none has been received")

    static let bluetoothAccessNotEnabled = NSLocalizedString("bluetoothAccessNotEnabled", tableName: filename, bundle: .main, value: "Bluetooth access is not enabled", comment: "Status banner when Bluetooth permission is denied or restricted")
    static let bluetoothAccessInstructions = NSLocalizedString("bluetoothAccessInstructions", tableName: filename, bundle: .main, value: "To connect, open Settings → Privacy & Security → Bluetooth and allow access for %@.", comment: "Bluetooth permission instructions. %@ is the installed app name")
    static let bluetoothAccessRestrictedInstructions = NSLocalizedString("bluetoothAccessRestrictedInstructions", tableName: filename, bundle: .main, value: "Device restrictions prevent Bluetooth access. Check Screen Time or contact your device administrator to enable access.", comment: "Instructions when device restrictions block Bluetooth permission")

    static let signalStrengthDisconnected = NSLocalizedString("signalStrengthDisconnected", tableName: filename, bundle: .main, value: "Disconnected", comment: "Signal value replacement while an always-on device is disconnected")
    static let signalStrength = NSLocalizedString("signalStrength", tableName: filename, bundle: .main, value: "Signal Strength", comment: "Bluetooth signal strength row")
    static let signalStrengthLastMeasurement = NSLocalizedString("signalStrengthLastMeasurement", tableName: filename, bundle: .main, value: "Last measurement", comment: "Elapsed time since RSSI measurement for intermittent devices")
    static let signalStrengthWeak = NSLocalizedString("signalStrengthWeak", tableName: filename, bundle: .main, value: "Weak", comment: "Weak reception end of RSSI gauge")
    static let signalStrengthStrong = NSLocalizedString("signalStrengthStrong", tableName: filename, bundle: .main, value: "Strong", comment: "Strong reception end of RSSI gauge")
    static let signalStrengthChartExplanation = NSLocalizedString("signalStrengthChartExplanation", tableName: filename, bundle: .main, value: "Live signal over the last two minutes. New measurements arrive about every second while connected.", comment: "Live RSSI chart timing and gaps")

    static let addHeartbeat = NSLocalizedString("addHeartbeat", tableName: filename, bundle: .main, value: "Add Heartbeat", comment: "Title of the generic heartbeat setup screen")
    static let nearbyDevices = NSLocalizedString("nearbyDevices", tableName: filename, bundle: .main, value: "Nearby Devices", comment: "Tab for picking a nearby Bluetooth device")
    static let nearbyLibreDevices = NSLocalizedString("nearbyLibreDevices", tableName: filename, bundle: .main, value: "Libre devices", comment: "Group of nearby Libre devices")
    static let nearbyOtherDevices = NSLocalizedString("nearbyOtherDevices", tableName: filename, bundle: .main, value: "Other devices", comment: "Group of other nearby Bluetooth devices")
    static let filterNearbyDevices = NSLocalizedString("filterNearbyDevices", tableName: filename, bundle: .main, value: "Filter by device name", comment: "Filter field for nearby heartbeat devices")
    static let noMatchingNearbyDevices = NSLocalizedString("noMatchingNearbyDevices", tableName: filename, bundle: .main, value: "No matching devices", comment: "Empty result when a nearby device name filter is applied")
    static let manualDeviceEntry = NSLocalizedString("manualDeviceEntry", tableName: filename, bundle: .main, value: "Manual Entry", comment: "Tab for entering a Bluetooth device name")
    static let heartbeatPreparation = NSLocalizedString("heartbeatPreparation", tableName: filename, bundle: .main, value: "Force-close the source app before connecting. You can reopen it once connected.", comment: "Preparation for connecting a generic heartbeat device")
    static let heartbeatManualPlaceholder = NSLocalizedString("heartbeatManualPlaceholder", tableName: filename, bundle: .main, value: "Name shown in Bluetooth settings", comment: "Placeholder for manual heartbeat device name entry")

    static func connectToNearbyDevice(named name: String) -> String {
        String(format: NSLocalizedString("connectToNearbyDevice", tableName: filename, bundle: .main, value: "Connect to %@?", comment: "Heartbeat picker confirmation. %@ is the Bluetooth device name."), name)
    }
    
    static let address: String = {
        return NSLocalizedString("address", tableName: filename, bundle: Bundle.main, value: "Address:", comment: "when M5Stack is shown, title of the cell with the address")
    }()

    static let status: String = {
        return NSLocalizedString("status", tableName: filename, bundle: Bundle.main, value: "Status:", comment: "when Bluetooth Peripheral is shown, title of the cell with the status")
    }()

    static let runningInCoexistenceMode: String = {
        return NSLocalizedString("runningInCoexistenceMode", tableName: filename, bundle: Bundle.main, value: "Running in Coexistence mode", comment: "Dexcom bluetooth status footer. Another app authenticates with the transmitter.")
    }()

    static let runningInPrimaryMode: String = {
        return NSLocalizedString("runningInPrimaryMode", tableName: filename, bundle: Bundle.main, value: "Running in Primary mode", comment: "Dexcom bluetooth status footer. This app controls the transmitter connection.")
    }()

    static let connectionDiagramOtherApp = NSLocalizedString("connectionDiagramOtherApp", tableName: filename, bundle: .main, value: "Other App", comment: "Other app label in the connection diagram")
    static let connectionMode = NSLocalizedString("dexcomConnectionMode", tableName: filename, bundle: .main, value: "Connection Mode", comment: "Title for the first Dexcom add-device step")
    static let primaryMode = NSLocalizedString("dexcomPrimaryMode", tableName: filename, bundle: .main, value: "Primary", comment: "Dexcom connection mode choice")
    static let coexistenceMode = NSLocalizedString("dexcomCoexistenceMode", tableName: filename, bundle: .main, value: "Coexistence", comment: "Dexcom connection mode choice")
    static let primaryModePickerOption = NSLocalizedString("dexcomPrimaryModePickerOption", tableName: filename, bundle: .main, value: "Primary Mode", comment: "Full title for the Dexcom primary connection mode")
    static let coexistenceModePickerOption = NSLocalizedString("dexcomCoexistenceModePickerOption", tableName: filename, bundle: .main, value: "Coexistence Mode", comment: "Full title for the Dexcom coexistence connection mode")
    static let dexcomConnectionModeSelectionExplanation = NSLocalizedString("dexcomConnectionModeSelectionExplanation", tableName: filename, bundle: .main, value: "Primary Mode connects this app directly and requires any other app that connects to the Dexcom device to be closed.\n\nCoexistence Mode relies on another app to maintain the Dexcom connection and receive readings.", comment: "Required explanation shown above the Dexcom connection mode picker")
    static let primaryModeAddFlowMessage = NSLocalizedString("dexcomPrimaryModeAddFlowMessage", tableName: filename, bundle: .main, value: "Connect directly as the main app. Disconnect any other app from this Dexcom.", comment: "Explanation below the Primary choice")
    static let coexistenceModeAddFlowMessage = NSLocalizedString("dexcomCoexistenceModeAddFlowMessage", tableName: filename, bundle: .main, value: "Share the connection with another app. Keep the Dexcom or CamAPS app working correctly in the background.", comment: "Explanation below the Coexistence choice")
    static let dexcomG6ModeSelectionFooter = NSLocalizedString("dexcomG6ModeSelectionFooter", tableName: filename, bundle: .main, value: "You can change the G6 connection mode later in the transmitter settings.", comment: "Footer below the G6 initial connection-mode choices")
    static let sensorCode = Texts_HomeView.sensorCode
    static let dexcomG7NoSensorLabelFound = NSLocalizedString("dexcomG7NoSensorLabelFound", tableName: filename, bundle: .main, value: "No Dexcom G7 sensor label was found in the photo.", comment: "No G7 Data Matrix found in selected photo")
    static let dexcomG7InvalidSensorLabelFound = NSLocalizedString("dexcomG7InvalidSensorLabelFound", tableName: filename, bundle: .main, value: "A Data Matrix was found, but it was not a valid Dexcom G7 sensor label.", comment: "Invalid G7 Data Matrix found in selected photo")
    
    static let connected: String = {
        return NSLocalizedString("connected", tableName: filename, bundle: Bundle.main, value: "Connected", comment: "when Bluetooth Peripheral is shown, connection status, connected")
    }()
    
    static let donotconnect: String = {
        return NSLocalizedString("donotconnect", tableName: filename, bundle: Bundle.main, value: "Stop Scanning", comment: "text in button top right, this button will disable automatic connect")
    }()
    
    static let selectAliasText: String = {
        return NSLocalizedString("selectAliasText", tableName: filename, bundle: Bundle.main, value: "Choose an alias for this bluetooth device, the name will be shown in the app and is easier for you to recognize", comment: "Bluetooth Peripheral view, when user clicks alias field")
    }()
    
    static let aliasAlreadyExists: String = {
        return NSLocalizedString("aliasAlreadyExists", tableName: filename, bundle: Bundle.main, value: "There is already a bluetooth device with this alias", comment: "Bluetooth Peripheral view, when user clicks alias field")
    }()
    
    static let confirmDeletionBluetoothPeripheral: String = {
        return NSLocalizedString("confirmDeletionPeripheral", tableName: filename, bundle: Bundle.main, value: "Do you want to delete bluetooth device: ", comment: "Bluetooth Peripheral view, when user clicks the trash button - this is not the complete sentence, it will be followed either by 'name' or 'alias', depending on the availability of an alias")
    }()
    
    static let bluetoothPeripheralAlias: String = {
        return NSLocalizedString("bluetoothPeripheralAlias", tableName: filename, bundle: Bundle.main, value: "Alias:", comment: "BluetoothPeripheral view, this is a name of a BluetoothPeripheral assigned by the user, to recognize the device")
    }()

    static let sensorSerialNumber: String = {
        return NSLocalizedString("SensorSerialNumber", tableName: filename, bundle: Bundle.main, value: "Sensor Serial Number:", comment: "BluetoothPeripheral view, text of the cell with the sensor serial number")
    }()
    
    static let sensorType: String = {
        return NSLocalizedString("sensorType", tableName: filename, bundle: Bundle.main, value: "Sensor Type:", comment: "BluetoothPeripheral view, text of the cell with the sensor type (only used for Libre)")
    }()
    
    static let serialNumber: String = {
        return NSLocalizedString("serialNumber", tableName: filename, bundle: Bundle.main, value: "Serial Number:", comment: "BluetoothPeripheral view, text of the cell with the serial number (this is not the sensor serial number")
    }()
    
    static let battery: String = {
        return NSLocalizedString("battery", tableName: filename, bundle: Bundle.main, value: "Battery", comment: "BluetoothPeripheral view, section title with battery info")
    }()

    static let batteryHistory = NSLocalizedString("batteryHistory", tableName: filename, bundle: .main, value: "Battery History", comment: "Title and row that open the saved battery history chart")
    static let batteryHistoryTransmitterID = NSLocalizedString("batteryHistoryTransmitterID", tableName: filename, bundle: .main, value: "Transmitter ID", comment: "Battery history row showing the Bluetooth device name")
    static let batteryHistoryNoData = NSLocalizedString("batteryHistoryNoData", tableName: filename, bundle: .main, value: "No battery history", comment: "Empty-state title before any genuine battery observation is saved")
    static let batteryHistoryBeginsAfterReading = NSLocalizedString("batteryHistoryBeginsAfterReading", tableName: filename, bundle: .main, value: "History begins after the next genuine battery reading.", comment: "Empty-state explanation for battery history")
    static let batteryHistoryRange = NSLocalizedString("batteryHistoryRange", tableName: filename, bundle: .main, value: "Range", comment: "Label for the battery history time-range selector")
    static let batteryHistoryRangeAccessibility = NSLocalizedString("batteryHistoryRangeAccessibility", tableName: filename, bundle: .main, value: "Battery history range", comment: "Accessibility label for the battery history time-range selector")
    static let batteryHistoryRangeExplanation = NSLocalizedString("batteryHistoryRangeExplanation", tableName: filename, bundle: .main, value: "Fixed ranges run from now back to the selected number of days. Gaps show periods without a reading.", comment: "Explanation below the battery history chart")
    static let batteryHistoryInactive = NSLocalizedString("batteryHistoryInactive", tableName: filename, bundle: .main, value: "Transmitter Inactive", comment: "Label identifying battery history for a disabled transmitter")
    static let batteryHistoryHistoricalRangeExplanation = NSLocalizedString("batteryHistoryHistoricalRangeExplanation", tableName: filename, bundle: .main, value: "Ranges end at the last recorded reading. Gaps show periods without a reading.", comment: "Section footer below an inactive transmitter battery history chart")

    static let versionCode: String = {
        return NSLocalizedString("versionCode", tableName: filename, bundle: Bundle.main, value: "Version Code", comment: "Dexcom G7 family firmware compatibility version code")
    }()

    static let voltageA: String = {
        return NSLocalizedString("voltageA", tableName: filename, bundle: Bundle.main, value: "Voltage A", comment: "Dexcom transmitter battery voltage A")
    }()

    static let voltageB: String = {
        return NSLocalizedString("voltageB", tableName: filename, bundle: Bundle.main, value: "Voltage B", comment: "Dexcom transmitter battery voltage B")
    }()

    static let waitingForData: String = {
        return NSLocalizedString("waitingForData", tableName: filename, bundle: Bundle.main, value: "Waiting for data...", comment: "Battery row before the first transmitter battery response")
    }()
    
    static let needsTransmitterId: String = {
        return NSLocalizedString("needsTransmitterId", tableName: filename, bundle: Bundle.main, value: "Missing Transmitter ID", comment: "cell text, if user needs to set the transmitter id")
    }()
    
    static let scan: String = {
        return NSLocalizedString("scan", tableName: filename, bundle: Bundle.main, value: "Scan", comment: "text in button to start scanning")
    }()

    static let medtrumNanoPumpScanNoticeTitle: String = {
        return NSLocalizedString("medtrumNanoPumpScanNoticeTitle", tableName: filename, bundle: Bundle.main, value: "Medtrum Nano Pump Connection", comment: "title of the notice shown before scanning for a Medtrum Nano Pump")
    }()

    static let medtrumNanoPumpScanNoticeMessage: String = {
        return NSLocalizedString(
            "medtrumNanoPumpScanNoticeMessage",
            tableName: filename,
            bundle: Bundle.main,
            value: "This option connects to the Medtrum Nano Pump, not directly to the Nano CGM transmitter.\n\nBefore scanning, make sure EasyPatch is running, connected to the pump, and receiving current CGM values.\n\nEasyPatch must remain running and continue receiving values at all times.",
            comment: "notice shown before scanning for a Medtrum Nano Pump, explaining that the CGM connection is relayed by the pump and requires EasyPatch"
        )
    }()

    static let libre2ScanNoticeTitle: String = {
        return NSLocalizedString("libre2ScanNoticeTitle", tableName: filename, bundle: Bundle.main, value: "Libre App Bluetooth", comment: "title of the notice shown before scanning for a Libre 2 sensor")
    }()

    static let libre2ScanNoticeMessage: String = {
        return NSLocalizedString(
            "libre2ScanNoticeMessage",
            tableName: filename,
            bundle: Bundle.main,
            value: "Before scanning, disable Bluetooth permission for the Libre app in your iPhone settings.\n\nBluetooth permission for the Libre app must remain disabled at all times. Otherwise, the Libre app may take over the sensor connection and stop this app from receiving values.",
            comment: "notice shown before scanning for a Libre 2 sensor, explaining that Bluetooth permission for the Libre app must remain disabled"
        )
    }()

    static let dexcomG6ScanNoticeTitle: String = {
        return NSLocalizedString("dexcomG6ScanNoticeTitle", tableName: filename, bundle: Bundle.main, value: "Dexcom App Connection", comment: "title of the notice shown before scanning for a Dexcom G6 or ONE transmitter")
    }()

    static let dexcomG6ScanNoticeMessage: String = {
        return NSLocalizedString(
            "dexcomG6ScanNoticeMessage",
            tableName: filename,
            bundle: Bundle.main,
            value: "Before scanning, force-close the Dexcom app or disable Bluetooth permission for it.\n\nThe Dexcom app must not be connected to the transmitter while this app is scanning or receiving values.",
            comment: "notice shown before scanning for a Dexcom G6 or ONE transmitter, explaining how to avoid a competing Dexcom app connection"
        )
    }()

    static let dexcomG7ScanNoticeTitle: String = {
        return NSLocalizedString("dexcomG7ScanNoticeTitle", tableName: filename, bundle: Bundle.main, value: "Dexcom G7 App Required", comment: "title of the notice shown before scanning for a Dexcom G7 sensor")
    }()

    static let dexcomG7ScanNoticeMessage: String = {
        return NSLocalizedString(
            "dexcomG7ScanNoticeMessage",
            tableName: filename,
            bundle: Bundle.main,
            value: "Before scanning, make sure the Dexcom G7 app is running in the background, connected to the sensor, and receiving current glucose values.\n\nThe Dexcom G7 app must remain running and continue receiving values at all times.",
            comment: "notice shown before scanning for a Dexcom G7 sensor, explaining that the Dexcom G7 app must remain running and receiving values"
        )
    }()
    
    static let readyToScan: String = {
        return NSLocalizedString("readyToScan", tableName: filename, bundle: Bundle.main, value: "Ready to Scan", comment: "text in status row, if ready to start scanning")
    }()
    
    static let scanning: String = {
        return NSLocalizedString("scanning", tableName: filename, bundle: Bundle.main, value: "Scanning", comment: "text in status row, if scanning ongoing")
    }()

    static let scanningForTransmitter: String = {
        return NSLocalizedString("scanningForTransmitter", tableName: filename, bundle: Bundle.main, value: "Scanning...", comment: "full status while discovering a new unknown Bluetooth transmitter")
    }()

    static let connecting: String = {
        return NSLocalizedString("connecting", tableName: filename, bundle: Bundle.main, value: "Connecting", comment: "compact status before the first successful Bluetooth connection after activation")
    }()

    static let connectingToTransmitter: String = {
        return NSLocalizedString("connectingToTransmitter", tableName: filename, bundle: Bundle.main, value: "Connecting...", comment: "full status before the first successful Bluetooth connection after activation")
    }()

    static let reconnecting: String = {
        return NSLocalizedString("reconnecting", tableName: filename, bundle: Bundle.main, value: "Reconnecting", comment: "compact warning status for an unexpectedly disconnected continuously connected device")
    }()

    static let reconnectingToTransmitter: String = {
        return NSLocalizedString("reconnectingToTransmitter", tableName: filename, bundle: Bundle.main, value: "Reconnecting...", comment: "full warning status for an unexpectedly disconnected continuously connected device")
    }()

    static let waiting: String = {
        return NSLocalizedString("waiting", tableName: filename, bundle: Bundle.main, value: "Waiting...", comment: "healthy status for an intermittent Dexcom device between normal Bluetooth advertisements; used in both full and compact presentations")
    }()
    
    static let disconnect: String = {
        return NSLocalizedString("disconnect", tableName: filename, bundle: Bundle.main, value: "Disconnect", comment: "button text, to disconnect")
    }()
    
    static let tryingToConnect: String = {
        return NSLocalizedString("tryingToConnect", tableName: filename, bundle: Bundle.main, value: "Scanning", comment: "text in status rown, when not connect but app is trying to connect")
    }()
    
    static let notTryingToConnect: String = {
        return NSLocalizedString("notTryingToConnect", tableName: filename, bundle: Bundle.main, value: "Not Scanning", comment: "text in status row, when not connected and app is not scanning")
    }()
    
    static let connect: String = {
        return NSLocalizedString("connect", tableName: filename, bundle: Bundle.main, value: "Connect", comment: "button text, to connect")
    }()
    
    static let connectedAt: String = {
        return NSLocalizedString("connectedAt", tableName: filename, bundle: Bundle.main, value: "Connected At:", comment: "cell text, where the connection timestamp is shown")
    }()
    
    static let disConnectedAt: String = {
        return NSLocalizedString("disConnectedAt", tableName: filename, bundle: Bundle.main, value: "Disconnected At:", comment: "cell text, where the disconnection timestamp is shown")
    }()
    
    static let resetRequired: String = {
        return NSLocalizedString("resetRequired", tableName: filename, bundle: Bundle.main, value: "Reset Transmitter", comment: "cell text, where user can select to reset a transmitter at next connect. Only for Dexcom")
    }()
    
    static let lastResetTimeStamp: String = {
        return NSLocalizedString("lastReset", tableName: filename, bundle: Bundle.main, value: "Last Reset:", comment: "cell text, shows when last reset was done, if known. Only for Dexcom")
    }()
    
    static let transmittterStartDate: String = {
        return NSLocalizedString("transmittterStartDate", tableName: filename, bundle: Bundle.main, value: "Transmitter Started", comment: "cell text, transmitter start time")
    }()
    
    static let transmittterExpiryDate: String = {
        return NSLocalizedString("transmittterExpiryDate", tableName: filename, bundle: Bundle.main, value: "Transmitter Expires", comment: "cell text, transmitter expiry date")
    }()

    static let transmitterExpiresLabel = NSLocalizedString("transmitterExpiresLabel", tableName: filename, bundle: .main, value: "Expires", comment: "Label before the transmitter expiry date in its information message")

    static let sensorStartDate: String = {
        return NSLocalizedString("sensorStartDate", tableName: filename, bundle: Bundle.main, value: "Sensor Started", comment: "cell text, sensor start time")
    }()
    
    static let lastResetTimeStampNotKnown: String = {
        return NSLocalizedString("lastResetNotKnown", tableName: filename, bundle: Bundle.main, value: "Last Reset Timestamp is not known", comment: "cell text, shows when last reset was done, if known. Only for Dexcom")
    }()
   
    static let transmitterResetResult: String = {
        return NSLocalizedString("transmitterResultResult", tableName: filename, bundle: Bundle.main, value: "Transmitter Reset Result", comment: "To give result about transitter result in notification body")
    }()
    
    static let bootLoader: String = {
        return NSLocalizedString("bootLoader", tableName: filename, bundle: Bundle.main, value: "Bootloader", comment: "row in bluetoothperipheral view, title")
    }()

    static let cannotActiveCGMInFollowerMode: String = {
        return NSLocalizedString("cannotActiveCGMInFollowerMode", tableName: filename, bundle: Bundle.main, value: "You cannot activate or connect to a CGM whilst in Follower Mode.", comment: "User tries to add a CGM or connect an already existing CGM, while in follower mode.")
    }()
    
    static let confirmDisconnectTitle: String = {
        return NSLocalizedString("confirmDisconnectTitle", tableName: filename, bundle: Bundle.main, value: "Confirm Disconnect", comment: "Disconnect transmitter, title")
    }()
    
    static let confirmDisconnectMessage: String = {
        return NSLocalizedString("confirmDisconnectMessage", tableName: filename, bundle: Bundle.main, value: "Click 'Disconnect' to confirm that you really want to disconnect from the transmitter.", comment: "Confirm that the user wants to really disconnect the transmitter, title")
    }()
    
    static let dexcomG6BluetoothSlot: String = {
        return NSLocalizedString("dexcomG6BluetoothSlot", tableName: filename, bundle: Bundle.main, value: "Bluetooth Channel", comment: "Dexcom G6 Bluetooth screen. Picker title for the authentication role/slot.")
    }()

    static let dexcomBluetoothChannelSelectionExplanation: String = {
        return NSLocalizedString("dexcomBluetoothChannelSelectionExplanation", tableName: filename, bundle: Bundle.main, value: "Choose the Bluetooth channel that this app will use. Select Mobile App unless you need to leave that channel available for another connection.", comment: "Required explanation shown above the Dexcom Bluetooth channel picker for every Dexcom model.")
    }()

    static let dexcomG6MobileAppSlot: String = {
        return NSLocalizedString("dexcomG6MobileAppSlot", tableName: filename, bundle: Bundle.main, value: "Slot 2: Mobile App (Default)", comment: "Dexcom G6 Bluetooth slot picker. Default mobile-app role.")
    }()

    static let dexcomG6MobileAppSlotShort: String = {
        return NSLocalizedString("dexcomG6MobileAppSlotShort", tableName: filename, bundle: Bundle.main, value: "Mobile App", comment: "Dexcom G6 Bluetooth screen. Compact detail value for the default mobile-app role.")
    }()

    static let dexcomG6MedicalDeviceSlot: String = {
        return NSLocalizedString("dexcomG6MedicalDeviceSlot", tableName: filename, bundle: Bundle.main, value: "Slot 1: Receiver or Pump", comment: "Dexcom G6 Bluetooth slot picker. Receiver-or-pump role.")
    }()

    static let dexcomG6MedicalDeviceSlotShort: String = {
        return NSLocalizedString("dexcomG6MedicalDeviceSlotShort", tableName: filename, bundle: Bundle.main, value: "Pump", comment: "Dexcom G6 Bluetooth screen. Compact detail value for the receiver or pump role.")
    }()

    static let dexcomG6AnubisSlot: String = {
        return NSLocalizedString("dexcomG6AnubisSlot", tableName: filename, bundle: Bundle.main, value: "Slot 3: Anubis Extra", comment: "Dexcom G6 Bluetooth slot picker. Extra slot implemented by Anubis transmitters.")
    }()

    static let dexcomG6AnubisSlotShort: String = {
        return NSLocalizedString("dexcomG6AnubisSlotShort", tableName: filename, bundle: Bundle.main, value: "Slot 3", comment: "Dexcom G6 Bluetooth screen. Compact detail value for the experimental Anubis third slot.")
    }()

    static let dexcomG6MobileAppSlotFooter: String = {
        return NSLocalizedString("dexcomG6MobileAppSlotFooter", tableName: filename, bundle: Bundle.main, value: "The Mobile App channel is the default for phone connections.", comment: "Dexcom G6 Bluetooth screen. Footer shown while the default mobile-app channel is selected.")
    }()

    static let dexcomG6MedicalDeviceSlotFooter: String = {
        return NSLocalizedString("dexcomG6MedicalDeviceSlotFooter", tableName: filename, bundle: Bundle.main, value: "The Receiver or Pump channel is normally reserved for the Dexcom receiver or a compatible pump. Using it for this app leaves the Mobile App channel available for a phone or another device.", comment: "Dexcom G6 Bluetooth screen. Footer shown while the receiver or pump channel is selected.")
    }()

    static let dexcomG6AnubisSlotFooter: String = {
        return NSLocalizedString("dexcomG6AnubisSlotFooter", tableName: filename, bundle: Bundle.main, value: "Slot 3 is available only on Anubis transmitters. It is experimental and leaves the Mobile App and Receiver or Pump channels available for other devices.", comment: "Dexcom G6 Bluetooth screen. Footer shown while the experimental Anubis third slot is selected.")
    }()

    static let dexcomG6BluetoothSlotUnavailableInCoexistenceMode: String = {
        return NSLocalizedString("dexcomG6BluetoothSlotUnavailableInCoexistenceMode", tableName: filename, bundle: Bundle.main, value: "Unavailable in Co-existence mode", comment: "Dexcom G6 Bluetooth screen. Footer shown when Bluetooth channel selection is disabled by Coexistence Mode.")
    }()

    static let dexcomG6MedicalDeviceSlotWarning: String = {
        return NSLocalizedString("dexcomG6MedicalDeviceSlotWarning", tableName: filename, bundle: Bundle.main, value: "The Receiver or Pump channel is normally reserved for a Dexcom receiver or compatible pump. Selecting it can prevent that device from connecting.\n\nUsing the Receiver or Pump channel should be considered for experimental use only. The selection takes effect on the next authentication.", comment: "Safety warning before selecting the experimental Dexcom G6 receiver-or-pump Bluetooth channel.")
    }()

    static let dexcomG6AnubisSlotWarning: String = {
        return NSLocalizedString("dexcomG6AnubisSlotWarning", tableName: filename, bundle: Bundle.main, value: "Slot 3 is an experimental channel available only on Anubis transmitters.\n\nUse Slot 3 for testing only. The selection takes effect on the next authentication.", comment: "Safety warning before selecting the experimental Anubis third Bluetooth slot.")
    }()

    static let dexcomG6CoexistenceModeFooter: String = {
        return NSLocalizedString("useOtherDexcomAppCoexistenceFooter", tableName: filename, bundle: Bundle.main, value: "Coexistence mode is selected. Another app such as Dexcom or CamAPS must keep running in the background.", comment: "Dexcom G6 Bluetooth screen. Footer explaining the selected coexistence mode.")
    }()

    static let dexcomG6PrimaryModeFooter: String = {
        return NSLocalizedString("useOtherDexcomAppPrimaryFooter", tableName: filename, bundle: Bundle.main, value: "Primary mode is selected. This app connects as the main app and controls the connection.", comment: "Dexcom G6 Bluetooth screen. Footer explaining the selected primary mode.")
    }()

    static let dexcomG7PairingCodeMessage: String = {
        return NSLocalizedString("dexcomG7PairingCodeMessage", tableName: filename, bundle: Bundle.main, value: "Enter the four-digit sensor pairing code from the current applicator. Primary mode cannot authenticate without this code.", comment: "Dexcom G7 bluetooth screen. Explanation for the native authentication pairing code.")
    }()

    static let dexcomG7BluetoothSlot: String = {
        return NSLocalizedString("dexcomG7BluetoothSlot", tableName: filename, bundle: Bundle.main, value: "Bluetooth Channel", comment: "Dexcom G7 Bluetooth screen. Picker title for the authentication role/slot.")
    }()

    static let dexcomG7MobileAppSlot: String = {
        return NSLocalizedString("dexcomG7MobileAppSlot", tableName: filename, bundle: Bundle.main, value: "Slot 2: Mobile App (Default)", comment: "Dexcom G7 Bluetooth slot picker. Default mobile-app role.")
    }()

    static let dexcomG7MobileAppSlotShort: String = {
        return NSLocalizedString("dexcomG7MobileAppSlotShort", tableName: filename, bundle: Bundle.main, value: "Mobile App", comment: "Dexcom G7 Bluetooth screen. Compact detail for the mobile-app role.")
    }()

    static let dexcomG7MedicalDeviceSlot: String = {
        return NSLocalizedString("dexcomG7MedicalDeviceSlot", tableName: filename, bundle: Bundle.main, value: "Slot 1: Receiver or Pump", comment: "Dexcom G7 Bluetooth slot picker. Receiver-or-pump role.")
    }()

    static let dexcomG7MedicalDeviceSlotShort: String = {
        return NSLocalizedString("dexcomG7MedicalDeviceSlotShort", tableName: filename, bundle: Bundle.main, value: "Pump", comment: "Dexcom G7 Bluetooth screen. Compact detail for the receiver-or-pump role.")
    }()

    static let dexcomG7SmartWatchSlot: String = {
        return NSLocalizedString("dexcomG7SmartWatchSlot", tableName: filename, bundle: Bundle.main, value: "Slot 3: Smart Watch", comment: "Dexcom G7 Bluetooth slot picker. Factory smart-watch role.")
    }()

    static let dexcomG7SmartWatchSlotShort: String = {
        return NSLocalizedString("dexcomG7SmartWatchSlotShort", tableName: filename, bundle: Bundle.main, value: "Smart Watch", comment: "Dexcom G7 Bluetooth screen. Compact detail for the smart-watch role.")
    }()

    static let dexcomG7MobileAppSlotFooter: String = {
        return NSLocalizedString("dexcomG7MobileAppSlotFooter", tableName: filename, bundle: Bundle.main, value: "The Mobile App channel (slot 2) is the default and is the currently validated native G7 connection.", comment: "Dexcom G7 Bluetooth screen. Footer for the default mobile-app channel.")
    }()

    static let dexcomG7MedicalDeviceSlotFooter: String = {
        return NSLocalizedString("dexcomG7MedicalDeviceSlotFooter", tableName: filename, bundle: Bundle.main, value: "The Receiver or Pump channel uses authentication slot 1.", comment: "Dexcom G7 Bluetooth screen. Footer for the receiver-or-pump channel.")
    }()

    static let dexcomG7SmartWatchSlotFooter: String = {
        return NSLocalizedString("dexcomG7SmartWatchSlotFooter", tableName: filename, bundle: Bundle.main, value: "The Smart Watch channel uses the factory authentication slot 3.", comment: "Dexcom G7 Bluetooth screen. Footer for the smart-watch channel.")
    }()
    
    static let dexcomG6CoexistenceModeSelectionMessage: String = {
        return String(format: NSLocalizedString("dexcomG6CoexistenceModeSelectionMessage", tableName: filename, bundle: Bundle.main, value: "Coexistence mode has been selected. Another app, such as Dexcom G6 or CamAPS, must connect to and authenticate with the G6 transmitter.\n\nKeep the other app running in the background or %@ will not receive readings.", comment: "Dexcom G6 Bluetooth screen. Message shown after selecting coexistence mode."), ConstantsHomeView.applicationName)
    }()

    static let dexcomG6PrimaryModeSelectionMessage: String = {
        return String(format: NSLocalizedString("dexcomG6PrimaryModeSelectionMessage", tableName: filename, bundle: Bundle.main, value: "Primary mode has been selected. %@ must be the only app connecting to and authenticating with the G6 transmitter.\n\nClose any other app that connects to the transmitter or disable its Bluetooth permission. Otherwise, %@ or the other app may not receive readings.", comment: "Dexcom G6 Bluetooth screen. Message shown after selecting primary mode."), ConstantsHomeView.applicationName, ConstantsHomeView.applicationName)
    }()
    
    static let nfcScanNeeded: String = {
        return NSLocalizedString("nfcScanNeeded", tableName: filename, bundle: Bundle.main, value: "NFC scan needed", comment: "text in status row, when waiting for a successful NFC scan before starting bluetooth scanning")
    }()
    
    static let nonFixedSlopeWarning: String = {
        return NSLocalizedString("nonFixedSlopeWarning", tableName: filename, bundle: Bundle.main, value: "Multi-point calibration is an advanced feature.\n\nPlease do not use this feature until you have read the calibration section of the online help and understand how it works.", comment: "text to inform the user that multi-point calibration is an advanced option and could be dangerous if used incorrectly")
    }()
    
    static let warmingUpUntil: String = {
        return NSLocalizedString("warmingUpUntil", tableName: filename, bundle: Bundle.main, value: "Warmup until", comment: "Compact sensor warm-up label followed by the localized completion time")
    }()
    
    static let nativeAlgorithm: String = {
        return NSLocalizedString("nativeAlgorithm", tableName: filename, bundle: Bundle.main, value: "Native Algorithm", comment: "native or transmitter algorithm type text")
    }()
    
    static let xDripAlgorithm: String = {
        return NSLocalizedString("xDripAlgorithm", tableName: filename, bundle: Bundle.main, value: "xDrip Algorithm", comment: "xDrip algorithm type text")
    }()
    
    static let confirmAlgorithmChangeToTransmitterMessage: String = {
        return NSLocalizedString("confirmAlgorithmChangeToTransmitterMessage", tableName: filename, bundle: Bundle.main, value: "Please confirm that you want to change back to the native/transmitter algorithm.", comment: "Confirm that the user wants to really change the transmitter or native algorithm type, message")
    }()
    
    static let confirmAlgorithmChangeToxDripMessage: String = {
        return NSLocalizedString("confirmAlgorithmChangeToxDripMessage", tableName: filename, bundle: Bundle.main, value: "Please confirm that you want to change the the xDrip algorithm.\n\nThis will stop readings for a short time and ask you for a initial calibration value when ready.", comment: "Confirm that the user wants to really change the xDrip algorithm type, message")
    }()
    
    static let confirmCalibrationChangeToSinglePointMessage: String = {
        return NSLocalizedString("confirmCalibrationChangeToSinglePointMessage", tableName: filename, bundle: Bundle.main, value: "Please confirm that you want to change the calibration type to the standard calibration\n\nThis will stop readings for a short time and ask you for a initial calibration value when ready.", comment: "Confirm that the user wants to really change the calibration type to multi-point, message")
    }()
    
    static let confirmCalibrationChangeToMultiPointMessage: String = {
        return NSLocalizedString("confirmCalibrationChangeToMultiPointMessage", tableName: filename, bundle: Bundle.main, value: "Please confirm that you want to change the calibration type to multi-point\n\n⚠️ Please note that this method is only for advanced users and could potentially give dangerous results if not correctly calibrated.\n\nIf you are unsure how to use this method, please press Cancel.", comment: "Confirm that the user wants to really change the calibration type to multi-point, message")
    }()
    
    static let confirm: String = {
        return NSLocalizedString("confirm", tableName: filename, bundle: Bundle.main, value: "Confirm", comment: "button text, confirm")
    }()
    
    static let maxSensorAgeInDaysOverridenAnubis: String = {
        return NSLocalizedString("maxSensorAgeInDaysOverridenAnubis", tableName: filename, bundle: Bundle.main, value: "Maximum Sensor Days", comment: "user can override the maximum sensor days if using an anubis transmitter")
    }()
    
    static let maxSensorAgeInDaysOverridenAnubisMessage = {
        return String(format: NSLocalizedString("maxSensorAgeInDaysOverridenAnubisMessage", tableName: filename, bundle: Bundle.main, value: "If using an Anubis transmitter, you can enter here the maximum number of days for the sensor lifetime (maximum %@)\n\nNote that this is only a visual reminder. It will not end the sensor session when reached.\n\nEnter 0 to use the default of %@ days", comment: "user can override the maximum sensor days if using an anubis transmitter"), ConstantsDexcomG5.maxSensorAgeInDaysOverridenAnubisMaximum.stringWithoutTrailingZeroes, ConstantsDexcomG5.maxSensorAgeInDays.stringWithoutTrailingZeroes)
    }()
    
    static let isAnubis: String = {
        return NSLocalizedString("isAnubis", tableName: filename, bundle: Bundle.main, value: "Is Anubis?", comment: "Dexcom bluetooth screen. Is it an anubis transmitter")
    }()
    
    static let readSuccess: String = {
        return NSLocalizedString("readSuccess", tableName: filename, bundle: Bundle.main, value: "Read Success", comment: "Bluetooth peripheral screen. row title for the read success line")
    }()

    static let readSuccessLast24Hours: String = {
        return NSLocalizedString("readSuccessLast24Hours", tableName: filename, bundle: Bundle.main, value: "Last 24 Hours", comment: "Bluetooth peripheral Read Success screen. Section title for the hourly read success timeline")
    }()

    static let readSuccessNow: String = {
        return NSLocalizedString("readSuccessNow", tableName: filename, bundle: Bundle.main, value: "Now", comment: "Bluetooth peripheral Read Success screen. Timeline axis label for the current time")
    }()

    static func readSuccessReadingsReceived(actual: Int, expected: Int) -> String {
        return String(format: NSLocalizedString("readSuccessReadingsReceived", tableName: filename, bundle: Bundle.main, value: "%d of %d readings received", comment: "Bluetooth peripheral Read Success screen. Summary of received readings out of expected readings"), actual, expected)
    }

    static func readSuccessCadenceFooter(bluetoothPeripheralType: String) -> String {
        return String(format: NSLocalizedString("readSuccessCadenceFooter", tableName: filename, bundle: Bundle.main, value: "Expected readings are based on the observed transmitter cadence for %@.", comment: "Bluetooth peripheral Read Success screen. Footer explaining how expected readings are calculated. Placeholder is the transmitter type"), bluetoothPeripheralType)
    }

    static let readSuccessLegendGood: String = {
        return NSLocalizedString("readSuccessLegendGood", tableName: filename, bundle: Bundle.main, value: "Good", comment: "Bluetooth peripheral Read Success screen. Timeline legend label for good read success")
    }()

    static let readSuccessLegendLow: String = {
        return NSLocalizedString("readSuccessLegendLow", tableName: filename, bundle: Bundle.main, value: "Low", comment: "Bluetooth peripheral Read Success screen. Timeline legend label for reduced read success")
    }()

    static let readSuccessLegendPoor: String = {
        return NSLocalizedString("readSuccessLegendPoor", tableName: filename, bundle: Bundle.main, value: "Poor", comment: "Bluetooth peripheral Read Success screen. Timeline legend label for poor read success")
    }()

    static let readSuccessLegendNoData: String = {
        return NSLocalizedString("readSuccessLegendNoData", tableName: filename, bundle: Bundle.main, value: "No data", comment: "Bluetooth peripheral Read Success screen. Timeline legend label when no readings are expected or available")
    }()

    static let readSuccessNoReadingsExpected: String = {
        return NSLocalizedString("readSuccessNoReadingsExpected", tableName: filename, bundle: Bundle.main, value: "No readings expected", comment: "Bluetooth peripheral Read Success screen. Accessibility label for timeline hours with no expected readings")
    }()

    static func readSuccessTimelineAccessibility(success: Double, actual: Int, expected: Int) -> String {
        return String(format: NSLocalizedString("readSuccessTimelineAccessibility", tableName: filename, bundle: Bundle.main, value: "%0.1f percent, %d of %d readings", comment: "Bluetooth peripheral Read Success screen. Accessibility label for an hourly timeline bucket"), success, actual, expected)
    }

    static let lastReadingFormat = NSLocalizedString("bluetoothperipheralview_lastReadingFormat", tableName: filename, bundle: .main, value: "Last reading %1$@ at %2$@", comment: "sensor's device screen without signal: value with unit, then the time")
    static let linkProblems = NSLocalizedString("bluetoothperipheralview_linkProblems", tableName: filename, bundle: .main, value: "Link problem", comment: "sensor's device screen: when the last link problem was")
    static let stepBluetoothOn = NSLocalizedString("bluetoothperipheralview_stepBluetoothOn", tableName: filename, bundle: .main, value: "Bluetooth is on", comment: "sensor's device screen without signal: a check that is fine")
    static let stepTurnBluetoothOn = NSLocalizedString("bluetoothperipheralview_stepTurnBluetoothOn", tableName: filename, bundle: .main, value: "Turn Bluetooth on", comment: "sensor's device screen without signal: a step to take")
    static let stepMoveCloser = NSLocalizedString("bluetoothperipheralview_stepMoveCloser", tableName: filename, bundle: .main, value: "Bring the phone closer to the sensor", comment: "sensor's device screen without signal: a step to take")
    static let stepCheckSensor = NSLocalizedString("bluetoothperipheralview_stepCheckSensor", tableName: filename, bundle: .main, value: "Check that the sensor is still in place", comment: "sensor's device screen without signal: a step to take")
    static let connectAgain = NSLocalizedString("bluetoothperipheralview_connectAgain", tableName: filename, bundle: .main, value: "Connect again", comment: "sensor's device screen without signal: button")
    static let linkLog = NSLocalizedString("bluetoothperipheralview_linkLog", tableName: filename, bundle: .main, value: "Log", comment: "sensor's device screen without signal: button that opens the connection log")
    static let groupSensor = NSLocalizedString("bluetoothperipheralview_groupSensor", tableName: filename, bundle: .main, value: "Sensor and calibration", comment: "sensor's device screen: row that opens the Sensor screen")
    static let groupSensorHint = NSLocalizedString("bluetoothperipheralview_groupSensorHint", tableName: filename, bundle: .main, value: "Time left, noise, site", comment: "sensor's device screen: what the Sensor screen holds")
    static let groupAlgorithm = NSLocalizedString("bluetoothperipheralview_groupAlgorithm", tableName: filename, bundle: .main, value: "Algorithm", comment: "sensor's device screen: row that opens the algorithm settings")
    static let groupCode = NSLocalizedString("bluetoothperipheralview_groupCode", tableName: filename, bundle: .main, value: "Code and sensitivity", comment: "sensor's device screen: row that opens the sensor's code")
    static let groupData = NSLocalizedString("bluetoothperipheralview_groupData", tableName: filename, bundle: .main, value: "Sensor data", comment: "sensor's device screen: row that opens battery, temperature and firmware")
    static let groupLog = NSLocalizedString("bluetoothperipheralview_groupLog", tableName: filename, bundle: .main, value: "Connection log", comment: "sensor's device screen: row that opens the connection log")
    static let groupLogHint = NSLocalizedString("bluetoothperipheralview_groupLogHint", tableName: filename, bundle: .main, value: "Last: %1$@, %2$@", comment: "sensor's device screen: time and text of the newest event of the connection log")
    static let groupReset = NSLocalizedString("bluetoothperipheralview_groupReset", tableName: filename, bundle: .main, value: "Sensor reset", comment: "sensor's device screen: row that opens the reset settings")

    static let linkTitle = NSLocalizedString("link_title", tableName: filename, bundle: .main, value: "Connection", comment: "title of the screen with a device's signal, received readings and battery")
    static let linkLastTwoMinutes = NSLocalizedString("link_lastTwoMinutes", tableName: filename, bundle: .main, value: "Last two minutes", comment: "connection screen: title over the chart of the signal")
    static let linkOldSignal = NSLocalizedString("link_oldSignal", tableName: filename, bundle: .main, value: "No fresh signal", comment: "connection screen: the last signal is too old to judge")
    static let linkReceived = NSLocalizedString("link_received", tableName: filename, bundle: .main, value: "Received in a day", comment: "connection screen: title over the readings of the last 24 hours")
    static let linkReceivedFormat = NSLocalizedString("link_receivedFormat", tableName: filename, bundle: .main, value: "%ld of %ld", comment: "connection screen: received and expected readings")
    static let linkSilenceFormat = NSLocalizedString("link_silenceFormat", tableName: filename, bundle: .main, value: "%1$@, %2$@ without readings", comment: "connection screen: start and length of the longest time without readings")
    static let linkBatteryGood = NSLocalizedString("link_batteryGood", tableName: filename, bundle: .main, value: "good", comment: "connection screen: state of the battery")
    static let linkBatteryLow = NSLocalizedString("link_batteryLow", tableName: filename, bundle: .main, value: "running low", comment: "connection screen: state of the battery")
    static let linkBatteryEmpty = NSLocalizedString("link_batteryEmpty", tableName: filename, bundle: .main, value: "almost empty", comment: "connection screen: state of the battery")
    static let linkVoltsFormat = NSLocalizedString("link_voltsFormat", tableName: filename, bundle: .main, value: "%@ V", comment: "connection screen: voltage of the battery")
    static let linkHint = NSLocalizedString("link_hint", tableName: filename, bundle: .main, value: "If the connection keeps dropping: bring the phone closer to the sensor, with no body between them.", comment: "connection screen: advice")
}

// MARK: - iCan

extension Texts_BluetoothPeripheralView {

    static let iCanScanNoticeTitle = NSLocalizedString("ican.scanNoticeTitle", tableName: filename, bundle: .main, value: "iCan Sensor Connection", comment: "Title of the notice shown before scanning for an iCan sensor")
    static let iCanScanNoticeMessage = NSLocalizedString("ican.scanNoticeMessage", tableName: filename, bundle: .main, value: "This app connects directly to an iCan (Sinocare) i3 or i6 sensor, but it cannot start a sensor. Start the sensor with the manufacturer's app first.\n\nBefore scanning, close the manufacturer's app: a sensor talks to one phone at a time. The iCan sensors found nearby are listed with their signal strength, pick yours. With several in range, hold the phone close to yours: it shows the strongest signal.\n\nScanning works only while this app is open. This driver has not been tried on a real sensor.", comment: "Notice shown before scanning for an iCan sensor")
    static let iCanSectionTitle = NSLocalizedString("ican.sectionTitle", tableName: filename, bundle: .main, value: "iCan sensor", comment: "Device screen section title")
    static let untestedSensorFooter = NSLocalizedString("sensor.untestedFooter", tableName: filename, bundle: .main, value: "Not yet tested on a real sensor. Check readings with a meter.", comment: "Footer of a sensor section whose driver has not been tried on a real sensor")
    static let iCanModel = NSLocalizedString("ican.model", tableName: filename, bundle: .main, value: "Model", comment: "iCan device screen row")
    static let iCanFamily = NSLocalizedString("ican.family", tableName: filename, bundle: .main, value: "Sensor family", comment: "iCan device screen row: product family the driver recognised from the model and serial")
    static let iCanSoftware = NSLocalizedString("ican.software", tableName: filename, bundle: .main, value: "Software", comment: "iCan device screen row")
    static let iCanAuthentication = NSLocalizedString("ican.authentication", tableName: filename, bundle: .main, value: "Authentication", comment: "iCan device screen row: vendor handshake result")
    static let iCanAuthAccepted = NSLocalizedString("ican.authAccepted", tableName: filename, bundle: .main, value: "Accepted", comment: "iCan authentication state")
    static let iCanAuthRejected = NSLocalizedString("ican.authRejected", tableName: filename, bundle: .main, value: "Rejected", comment: "iCan authentication state")
    static let iCanAuthNotTried = NSLocalizedString("ican.authNotTried", tableName: filename, bundle: .main, value: "Not tried yet", comment: "iCan authentication state")
    static let iCanCalibration = NSLocalizedString("ican.calibration", tableName: filename, bundle: .main, value: "Factory calibration", comment: "iCan device screen row: calibration marker reported by the sensor")
    static let iCanCalibrationNotInstalled = NSLocalizedString("ican.calibrationNotInstalled", tableName: filename, bundle: .main, value: "Not installed", comment: "iCan calibration marker 0xFFFF")
    static let iCanCalibrationMarkerFormat = NSLocalizedString("ican.calibrationMarkerFormat", tableName: filename, bundle: .main, value: "Marker %d", comment: "iCan calibration marker value")
    static let iCanSensorState = NSLocalizedString("ican.sensorState", tableName: filename, bundle: .main, value: "Sensor state", comment: "iCan device screen row")
    static let iCanStateIdle = NSLocalizedString("ican.stateIdle", tableName: filename, bundle: .main, value: "Not started", comment: "iCan sensor state")
    static let iCanStateWarmup = NSLocalizedString("ican.stateWarmup", tableName: filename, bundle: .main, value: "Warming up", comment: "iCan sensor state")
    static let iCanStateRunning = NSLocalizedString("ican.stateRunning", tableName: filename, bundle: .main, value: "Running", comment: "iCan sensor state")
    static let iCanStateEnded = NSLocalizedString("ican.stateEnded", tableName: filename, bundle: .main, value: "Ended", comment: "iCan sensor state")
    static let iCanStateUnknownFormat = NSLocalizedString("ican.stateUnknownFormat", tableName: filename, bundle: .main, value: "Unknown (%d)", comment: "iCan sensor state byte not recognised")
    static let iCanSensorStart = NSLocalizedString("ican.sensorStart", tableName: filename, bundle: .main, value: "Session start", comment: "iCan device screen row")
    static let iCanRatedEnd = NSLocalizedString("ican.ratedEnd", tableName: filename, bundle: .main, value: "Rated end", comment: "iCan device screen row: session start plus the rated life of the model")
    static let iCanExpectedEnd = NSLocalizedString("ican.expectedEnd", tableName: filename, bundle: .main, value: "Expected end", comment: "iCan device screen row: session start plus the 28-day advisory life (JugglucoNG), the life shown on Home")
    static let iCanLastReading = NSLocalizedString("ican.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "iCan device screen row")
    static let iCanWaitingForReading = NSLocalizedString("ican.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for reading", comment: "iCan device screen row before the first reading")
    static let iCanLastLinkProblem = NSLocalizedString("ican.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "iCan device screen row")
    static let iCanNoLinkProblem = NSLocalizedString("ican.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "iCan device screen row")
    static let iCanProblemLinkLost = NSLocalizedString("ican.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "iCan link problem")
    static let iCanProblemNoAnswer = NSLocalizedString("ican.problemNoAnswer", tableName: filename, bundle: .main, value: "Sensor not responding", comment: "iCan link problem")
    static let iCanProblemRejected = NSLocalizedString("ican.problemRejected", tableName: filename, bundle: .main, value: "Authentication rejected", comment: "iCan link problem")
    static let iCanProblemNoReadings = NSLocalizedString("ican.problemNoReadings", tableName: filename, bundle: .main, value: "No readings while connected", comment: "iCan link problem")
    static let iCanProblemHistoryRefused = NSLocalizedString("ican.problemHistoryRefused", tableName: filename, bundle: .main, value: "History request refused", comment: "iCan link problem")
    static let iCanProblemNotACGM = NSLocalizedString("ican.problemNotACGM", tableName: filename, bundle: .main, value: "Device is not an iCan sensor", comment: "iCan link problem")
    static let iCanProblemNotStarted = NSLocalizedString("ican.problemNotStarted", tableName: filename, bundle: .main, value: "Sensor not started: start it with the manufacturer's app", comment: "iCan link problem")
    static let iCanProblemEnded = NSLocalizedString("ican.problemEnded", tableName: filename, bundle: .main, value: "Sensor session ended", comment: "iCan link problem")

    static func iCanProblem(_ problem: ICanLinkProblem) -> String {
        switch problem {
        case .linkLost: return iCanProblemLinkLost
        case .noAuthenticationAnswer: return iCanProblemNoAnswer
        case .authenticationRejected: return iCanProblemRejected
        case .noReadings: return iCanProblemNoReadings
        case .historyRefused: return iCanProblemHistoryRefused
        case .notACGM: return iCanProblemNotACGM
        case .sensorNotStarted: return iCanProblemNotStarted
        case .sensorEnded: return iCanProblemEnded
        }
    }
}

// MARK: - AiDex

extension Texts_BluetoothPeripheralView {

    static let aiDexScanNoticeTitle = NSLocalizedString("aidex.scanNoticeTitle", tableName: filename, bundle: .main, value: "AiDex Sensor Connection", comment: "Title of the notice shown before scanning for an AiDex sensor")
    static let aiDexScanNoticeMessage = NSLocalizedString("aidex.scanNoticeMessage", tableName: filename, bundle: .main, value: "This app connects directly to an AiDex X or LinX sensor and starts one that has not been started yet. Sensors of the F series (named AiDEX F-…) need a key from the manufacturer's cloud, which this app does not use, so they cannot be connected.\n\nBefore scanning, close the manufacturer's app: a sensor talks to one phone at a time. The AiDex sensors found nearby are listed with their name (it carries the serial number) and signal strength, pick yours. If iOS asks to pair with the sensor, accept.\n\nScanning works only while this app is open. This driver has not been tried on a real sensor.", comment: "Notice shown before scanning for an AiDex sensor")
    static let aiDexSectionTitle = NSLocalizedString("aidex.sectionTitle", tableName: filename, bundle: .main, value: "AiDex sensor", comment: "Device screen section title")
    static let aiDexModel = NSLocalizedString("aidex.model", tableName: filename, bundle: .main, value: "Model", comment: "AiDex device screen row")
    static let aiDexWearTime = NSLocalizedString("aidex.wearTime", tableName: filename, bundle: .main, value: "Rated wear time", comment: "AiDex device screen row: wear days the sensor reported")
    static let aiDexWearDaysFormat = NSLocalizedString("aidex.wearDaysFormat", tableName: filename, bundle: .main, value: "%d days", comment: "AiDex wear time value")
    static let aiDexPairingKey = NSLocalizedString("aidex.pairingKey", tableName: filename, bundle: .main, value: "Pairing key", comment: "AiDex device screen row: the key the sensor handed out")
    static let aiDexPairingKeyStored = NSLocalizedString("aidex.pairingKeyStored", tableName: filename, bundle: .main, value: "Stored on this phone", comment: "AiDex pairing key state")
    static let aiDexPairingKeyNotStored = NSLocalizedString("aidex.pairingKeyNotStored", tableName: filename, bundle: .main, value: "Not stored yet", comment: "AiDex pairing key state")
    static let aiDexSessionStart = NSLocalizedString("aidex.sessionStart", tableName: filename, bundle: .main, value: "Session start", comment: "AiDex device screen row")
    static let aiDexExpectedEnd = NSLocalizedString("aidex.expectedEnd", tableName: filename, bundle: .main, value: "Expected end", comment: "AiDex device screen row: session start plus the wear time")
    static let aiDexBattery = NSLocalizedString("aidex.battery", tableName: filename, bundle: .main, value: "Sensor battery", comment: "AiDex device screen row: battery voltage from the keepalive frames")
    static let aiDexBatteryFormat = NSLocalizedString("aidex.batteryFormat", tableName: filename, bundle: .main, value: "%.2f V", comment: "AiDex battery voltage in volts")
    static let aiDexLastReading = NSLocalizedString("aidex.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "AiDex device screen row")
    static let aiDexWaitingForReading = NSLocalizedString("aidex.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for reading", comment: "AiDex device screen row before the first reading")
    static let aiDexLastLinkProblem = NSLocalizedString("aidex.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "AiDex device screen row")
    static let aiDexNoLinkProblem = NSLocalizedString("aidex.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "AiDex device screen row")
    static let aiDexProblemLinkLost = NSLocalizedString("aidex.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "AiDex link problem")
    static let aiDexProblemKeyExchange = NSLocalizedString("aidex.problemKeyExchange", tableName: filename, bundle: .main, value: "Key exchange with the sensor failed", comment: "AiDex link problem")
    static let aiDexProblemSavedKeyRejected = NSLocalizedString("aidex.problemSavedKeyRejected", tableName: filename, bundle: .main, value: "Stored pairing key rejected by the sensor", comment: "AiDex link problem")
    static let aiDexProblemPairingRefused = NSLocalizedString("aidex.problemPairingRefused", tableName: filename, bundle: .main, value: "Sensor refused to pair: keep other phones and apps away from it", comment: "AiDex link problem")
    static let aiDexProblemUnsupportedFSeries = NSLocalizedString("aidex.problemUnsupportedFSeries", tableName: filename, bundle: .main, value: "F-series sensor: needs a manufacturer's cloud key, not supported", comment: "AiDex link problem")
    static let aiDexProblemSerialUnknown = NSLocalizedString("aidex.problemSerialUnknown", tableName: filename, bundle: .main, value: "Sensor serial number not found in its Bluetooth name", comment: "AiDex link problem")
    static let aiDexProblemNoReadings = NSLocalizedString("aidex.problemNoReadings", tableName: filename, bundle: .main, value: "No readings while connected", comment: "AiDex link problem")
    static let aiDexProblemHistoryFailed = NSLocalizedString("aidex.problemHistoryFailed", tableName: filename, bundle: .main, value: "History download did not finish", comment: "AiDex link problem")
    static let aiDexProblemNotStarted = NSLocalizedString("aidex.problemNotStarted", tableName: filename, bundle: .main, value: "Sensor not started", comment: "AiDex link problem")
    static let aiDexProblemEnded = NSLocalizedString("aidex.problemEnded", tableName: filename, bundle: .main, value: "Sensor session ended", comment: "AiDex link problem")
    static let aiDexProblemNotAnAiDex = NSLocalizedString("aidex.problemNotAnAiDex", tableName: filename, bundle: .main, value: "Device is not an AiDex sensor", comment: "AiDex link problem")
    static let aiDexProblemPairingRemoved = NSLocalizedString("aidex.problemPairingRemoved", tableName: filename, bundle: .main, value: "Sensor forgot the pairing: forget it in iPhone Settings > Bluetooth", comment: "AiDex link problem: the sensor erased the bond this phone still holds")
    static let aiDexCalibrationNotSent = NSLocalizedString("aidex.calibrationNotSent", tableName: filename, bundle: .main, value: "Not sent: the sensor was not reachable in time. Enter the value again.", comment: "AiDex calibration written to the sensor: it could not be written in time")
    static let aiDexCalibrationUnanswered = NSLocalizedString("aidex.calibrationUnanswered", tableName: filename, bundle: .main, value: "The sensor did not answer. It may still have taken the value.", comment: "AiDex calibration written to the sensor: no reply")
    static let aiDexCalibrateInSensor = NSLocalizedString("aidex.calibrateInSensor", tableName: filename, bundle: .main, value: "Calibrate in the sensor", comment: "AiDex device screen switch: fingersticks are written to the sensor")
    static let aiDexCalibrateInSensorMessage = NSLocalizedString("aidex.calibrateInSensorMessage", tableName: filename, bundle: .main, value: "Each fingerstick you enter is written into the sensor and cannot be taken back. xDrip's own calibrations stop applying to new readings of this sensor. Once a value is in the sensor, this stays on until a new session.\n\nNot yet tested on a real sensor.", comment: "AiDex alert before turning on calibration in the sensor")
    static let aiDexCalibrateInSensorTurnOn = NSLocalizedString("aidex.calibrateInSensorTurnOn", tableName: filename, bundle: .main, value: "Turn On", comment: "AiDex alert button turning on calibration in the sensor")
    static let aiDexReset = NSLocalizedString("aidex.reset", tableName: filename, bundle: .main, value: "Reset sensor", comment: "AiDex device screen button")
    static let aiDexResetMessage = NSLocalizedString("aidex.resetMessage", tableName: filename, bundle: .main, value: "The sensor erases its readings and calibrations, forgets this phone and starts a new session. Readings after the rated life can be wrong.\n\nNot yet tested on a real sensor.", comment: "AiDex alert before the lifecycle reset")
    static let aiDexResetAccepted = NSLocalizedString("aidex.resetAccepted", tableName: filename, bundle: .main, value: "The sensor accepted the reset. It reconnects and starts a new session in about a minute. If it does not, forget it in iPhone Settings > Bluetooth.", comment: "AiDex reset result")
    static let aiDexResetRefused = NSLocalizedString("aidex.resetRefused", tableName: filename, bundle: .main, value: "The sensor refused the reset. Nothing changed.", comment: "AiDex reset result")
    static let aiDexResetNoAnswer = NSLocalizedString("aidex.resetNoAnswer", tableName: filename, bundle: .main, value: "The sensor did not confirm the reset. Check the session start after it reconnects.", comment: "AiDex reset result")
    static let aiDexResetNotSent = NSLocalizedString("aidex.resetNotSent", tableName: filename, bundle: .main, value: "Not sent: the sensor is not connected.", comment: "AiDex reset result")

    static func aiDexProblem(_ problem: AiDexLinkProblem) -> String {
        switch problem {
        case .linkLost: return aiDexProblemLinkLost
        case .keyExchangeFailed: return aiDexProblemKeyExchange
        case .savedKeyRejected: return aiDexProblemSavedKeyRejected
        case .pairingRefused: return aiDexProblemPairingRefused
        case .unsupportedFSeries: return aiDexProblemUnsupportedFSeries
        case .serialUnknown: return aiDexProblemSerialUnknown
        case .noReadings: return aiDexProblemNoReadings
        case .historyFailed: return aiDexProblemHistoryFailed
        case .sensorNotStarted: return aiDexProblemNotStarted
        case .sensorEnded: return aiDexProblemEnded
        case .notAnAiDex: return aiDexProblemNotAnAiDex
        case .pairingRemoved: return aiDexProblemPairingRemoved
        }
    }

    static func aiDexResetResult(_ result: AiDexResetResult) -> String {
        switch result {
        case .accepted: return aiDexResetAccepted
        case .refused: return aiDexResetRefused
        case .noAnswer: return aiDexResetNoAnswer
        case .notSent: return aiDexResetNotSent
        }
    }
}

// MARK: - Anytime

extension Texts_BluetoothPeripheralView {

    static let anytimeScanNoticeTitle = NSLocalizedString("anytime.scanNoticeTitle", tableName: filename, bundle: .main, value: "Anytime Sensor Connection", comment: "Title of the notice shown before scanning for an Anytime sensor")
    static let anytimeScanNoticeMessage = NSLocalizedString("anytime.scanNoticeMessage", tableName: filename, bundle: .main, value: "This app connects directly to an Anytime (Yuwell) transmitter of the CT2, CT4 or CT5 family and binds it to this phone. The CT2.5 and CT3 lines compute their glucose in a manufacturer's native library that this app does not have, so they are refused.\n\nBefore scanning, close the manufacturer's app: a transmitter talks to one phone at a time. The supported Anytime transmitters found nearby are listed with their name and signal strength, pick yours.\n\nScanning works only while this app is open. This driver has not been tried on a real sensor.", comment: "Notice shown before scanning for an Anytime sensor")
    static let anytimeSectionTitle = NSLocalizedString("anytime.sectionTitle", tableName: filename, bundle: .main, value: "Anytime sensor", comment: "Device screen section title")
    static let anytimeSectionFooter = NSLocalizedString("anytime.sectionFooter", tableName: filename, bundle: .main, value: "Estimates from current after the rated life are less accurate and look like ordinary readings. Not yet tested on a real sensor; check readings with a meter.", comment: "Footer of the Anytime section on the device screen")
    static let anytimeFamily = NSLocalizedString("anytime.family", tableName: filename, bundle: .main, value: "Sensor family", comment: "Anytime device screen row")
    static let anytimeBluetoothName = NSLocalizedString("anytime.bluetoothName", tableName: filename, bundle: .main, value: "Bluetooth name", comment: "Anytime device screen row: the name the transmitter advertises")
    static let anytimeTransmitterVersion = NSLocalizedString("anytime.transmitterVersion", tableName: filename, bundle: .main, value: "Transmitter version", comment: "Anytime device screen row")
    static let anytimeBound = NSLocalizedString("anytime.bound", tableName: filename, bundle: .main, value: "Bound to this phone", comment: "Anytime device screen row")
    static let anytimeSensorCode = NSLocalizedString("anytime.sensorCode", tableName: filename, bundle: .main, value: "Sensor code", comment: "Anytime device screen row: the factory calibration code")
    static let anytimeCodeSectionTitle = NSLocalizedString("anytime.codeSectionTitle", tableName: filename, bundle: .main, value: "Sensor code (CT4)", comment: "Section title for the CT4 sensor box code")
    static let anytimeCodeFooter = NSLocalizedString("anytime.codeFooter", tableName: filename, bundle: .main, value: "Optional. Sets the CT4 calibration slope.", comment: "Footer of the CT4 code section on the device screen")
    static let anytimeCodeAddFooter = NSLocalizedString("anytime.codeAddFooter", tableName: filename, bundle: .main, value: "Optional, only for CT4.", comment: "Footer of the CT4 code section on the add screen")
    static let anytimeCodeNotEntered = NSLocalizedString("anytime.codeNotEntered", tableName: filename, bundle: .main, value: "Not entered", comment: "Shown in place of the sensor code when there is none")
    static let anytimeCodeValueFormat = NSLocalizedString("anytime.codeValueFormat", tableName: filename, bundle: .main, value: "K %.2f · R %.2f", comment: "Calibration slope K and intercept R of the sensor code")
    static let anytimeScanCode = NSLocalizedString("anytime.scanCode", tableName: filename, bundle: .main, value: "Scan code", comment: "Button that reads the sensor box code with the camera")
    static let anytimeEnterCode = NSLocalizedString("anytime.enterCode", tableName: filename, bundle: .main, value: "Type code", comment: "Button that opens a text field for the sensor box code")
    static let anytimeRemoveCode = NSLocalizedString("anytime.removeCode", tableName: filename, bundle: .main, value: "Remove code", comment: "Button and alert title that remove the entered sensor code")
    static let anytimeRemoveCodeMessage = NSLocalizedString("anytime.removeCodeMessage", tableName: filename, bundle: .main, value: "The CT4 will use the standard calibration slope again.", comment: "Alert message before removing the sensor code")
    static let anytimeCodeEntryMessage = NSLocalizedString("anytime.codeEntryMessage", tableName: filename, bundle: .main, value: "The calibration code printed on the CT4 sensor box.", comment: "Message of the sensor code text field")
    static let anytimeCodeScannerTitle = NSLocalizedString("anytime.codeScannerTitle", tableName: filename, bundle: .main, value: "Sensor box code", comment: "Title of the sensor code scanner")
    static let anytimeCodeScannerGuidance = NSLocalizedString("anytime.codeScannerGuidance", tableName: filename, bundle: .main, value: "Point the camera at the code on the sensor box.", comment: "Guidance in the sensor code scanner")
    static let anytimeCodeNotRecognised = NSLocalizedString("anytime.codeNotRecognised", tableName: filename, bundle: .main, value: "This is not an Anytime sensor code.", comment: "Error for a code that is not an Anytime sensor code")
    static let anytimeCodeHasNoCalibration = NSLocalizedString("anytime.codeHasNoCalibration", tableName: filename, bundle: .main, value: "This looks like the product label, not the calibration code.", comment: "Error for a product (UDI) label")
    static let anytimeSessionStart = NSLocalizedString("anytime.sessionStart", tableName: filename, bundle: .main, value: "Session start", comment: "Anytime device screen row")
    static let anytimeExpectedEnd = NSLocalizedString("anytime.expectedEnd", tableName: filename, bundle: .main, value: "Expected end", comment: "Anytime device screen row: session start plus the rated life")
    static let anytimeRecordNumber = NSLocalizedString("anytime.recordNumber", tableName: filename, bundle: .main, value: "Latest record number", comment: "Anytime device screen row: the sensor's glucose record counter")
    static let anytimeBattery = NSLocalizedString("anytime.battery", tableName: filename, bundle: .main, value: "Transmitter battery", comment: "Anytime device screen row")
    static let anytimeBatteryVoltsFormat = NSLocalizedString("anytime.batteryVoltsFormat", tableName: filename, bundle: .main, value: "%.2f V", comment: "Anytime battery voltage in volts")
    static let anytimeBatteryVoltsPercentFormat = NSLocalizedString("anytime.batteryVoltsPercentFormat", tableName: filename, bundle: .main, value: "%.2f V · %d %%", comment: "Anytime battery voltage in volts and percent")
    static let anytimeBatteryPercentFormat = NSLocalizedString("anytime.batteryPercentFormat", tableName: filename, bundle: .main, value: "%d %%", comment: "Anytime battery in percent")
    static let anytimeLastReading = NSLocalizedString("anytime.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "Anytime device screen row")
    static let anytimeLastReadingEstimatedFormat = NSLocalizedString("anytime.lastReadingEstimatedFormat", tableName: filename, bundle: .main, value: "%@ · estimated from current", comment: "Anytime last reading with the note that the value was estimated from the sensor current")
    static let anytimeWaitingForReading = NSLocalizedString("anytime.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for reading", comment: "Anytime device screen row before the first reading")
    static let anytimeWorkingCurrent = NSLocalizedString("anytime.workingCurrent", tableName: filename, bundle: .main, value: "Working electrode current", comment: "Anytime device screen row")
    static let anytimeBaselineCurrent = NSLocalizedString("anytime.baselineCurrent", tableName: filename, bundle: .main, value: "Baseline current", comment: "Anytime device screen row")
    static let anytimeCurrentFormat = NSLocalizedString("anytime.currentFormat", tableName: filename, bundle: .main, value: "%.2f nA", comment: "Anytime current in nanoamperes")
    static let anytimeTemperature = NSLocalizedString("anytime.temperature", tableName: filename, bundle: .main, value: "Temperature", comment: "Anytime device screen row")
    static let anytimeTemperatureFormat = NSLocalizedString("anytime.temperatureFormat", tableName: filename, bundle: .main, value: "%.1f °C", comment: "Anytime temperature in degrees Celsius")
    static let anytimeCounterVoltage = NSLocalizedString("anytime.counterVoltage", tableName: filename, bundle: .main, value: "Counter electrode voltage", comment: "Anytime device screen row")
    static let anytimeCounterVoltageFormat = NSLocalizedString("anytime.counterVoltageFormat", tableName: filename, bundle: .main, value: "%d mV", comment: "Anytime counter electrode voltage in millivolts")
    static let anytimeCurrentEstimateTitle = NSLocalizedString("anytime.currentEstimateTitle", tableName: filename, bundle: .main, value: "Estimate from current after rated life", comment: "Anytime device screen toggle: estimate glucose from the sensor current once a CT5 stops computing glucose")
    static let anytimeCurrentScale = NSLocalizedString("anytime.currentScale", tableName: filename, bundle: .main, value: "Current to glucose scale", comment: "Anytime device screen row: learned while the transmitter still computed glucose")
    static let anytimeCurrentScaleFormat = NSLocalizedString("anytime.currentScaleFormat", tableName: filename, bundle: .main, value: "%.2f (%d samples)", comment: "Anytime current scale with the number of samples it was learned from")
    static let anytimeLastLinkProblem = NSLocalizedString("anytime.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "Anytime device screen row")
    static let anytimeNoLinkProblem = NSLocalizedString("anytime.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "Anytime device screen row")
    static let anytimeProblemLinkLost = NSLocalizedString("anytime.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "Anytime link problem")
    static let anytimeProblemNotAnAnytime = NSLocalizedString("anytime.problemNotAnAnytime", tableName: filename, bundle: .main, value: "Device is not a supported Anytime transmitter", comment: "Anytime link problem")
    static let anytimeProblemUnsupportedFamily = NSLocalizedString("anytime.problemUnsupportedFamily", tableName: filename, bundle: .main, value: "Unsupported family: its glucose needs a native library this app does not have", comment: "Anytime link problem")
    static let anytimeProblemHandshakeStalled = NSLocalizedString("anytime.problemHandshakeStalled", tableName: filename, bundle: .main, value: "The start-up exchange got no answer", comment: "Anytime link problem")
    static let anytimeProblemProtocolTimeout = NSLocalizedString("anytime.problemProtocolTimeout", tableName: filename, bundle: .main, value: "The transmitter stopped answering commands", comment: "Anytime link problem")
    static let anytimeProblemCheckMalformed = NSLocalizedString("anytime.problemCheckMalformed", tableName: filename, bundle: .main, value: "The status reply was not understood", comment: "Anytime link problem")
    static let anytimeProblemLowBattery = NSLocalizedString("anytime.problemLowBattery", tableName: filename, bundle: .main, value: "Transmitter battery is low", comment: "Anytime link problem")
    static let anytimeProblemBindNeverStreamed = NSLocalizedString("anytime.problemBindNeverStreamed", tableName: filename, bundle: .main, value: "Reconnected with a stored key but no data followed", comment: "Anytime link problem")
    static let anytimeProblemNoData = NSLocalizedString("anytime.problemNoData", tableName: filename, bundle: .main, value: "No sensor data while connected", comment: "Anytime link problem")
    static let anytimeProblemHistoryFailed = NSLocalizedString("anytime.problemHistoryFailed", tableName: filename, bundle: .main, value: "History download did not finish", comment: "Anytime link problem")
    static let anytimeProblemSensorRestarted = NSLocalizedString("anytime.problemSensorRestarted", tableName: filename, bundle: .main, value: "The sensor's record counter went back: treated as a new session", comment: "Anytime link problem")
    static let anytimeCalibrateInSensor = NSLocalizedString("anytime.calibrateInSensor", tableName: filename, bundle: .main, value: "Calibrate in the transmitter", comment: "Anytime device screen switch: fingersticks are written into the transmitter")
    static let anytimeCalibrateInSensorMessage = NSLocalizedString("anytime.calibrateInSensorMessage", tableName: filename, bundle: .main, value: "Each fingerstick you enter is written into the transmitter and cannot be taken back. xDrip's own calibrations stop applying to new readings of this sensor. Once a value is in the transmitter, this stays on until a new session.\n\nNot yet tested on a real sensor.", comment: "Anytime alert before turning on calibration in the transmitter")
    static let anytimeCalibrateInSensorTurnOn = NSLocalizedString("anytime.calibrateInSensorTurnOn", tableName: filename, bundle: .main, value: "Turn On", comment: "Anytime alert button turning on calibration in the transmitter")
    static let anytimeRestart = NSLocalizedString("anytime.restart", tableName: filename, bundle: .main, value: "Restart sensor", comment: "Anytime device screen button and alert title")
    static let anytimeRestartMessage = NSLocalizedString("anytime.restartMessage", tableName: filename, bundle: .main, value: "End the current transmitter session and start a fresh pairing cycle? Existing glucose history will stay in the app.\n\nNot yet tested on a real sensor.", comment: "Anytime alert before the restart")
    static let anytimeRestartAccepted = NSLocalizedString("anytime.restartAccepted", tableName: filename, bundle: .main, value: "The transmitter ended the session. Keep the app open: it reconnects in about 15 seconds and starts a new one.", comment: "Anytime restart result")
    static let anytimeRestartRefused = NSLocalizedString("anytime.restartRefused", tableName: filename, bundle: .main, value: "The transmitter refused the restart. Nothing changed.", comment: "Anytime restart result")
    static let anytimeRestartNotConfirmed = NSLocalizedString("anytime.restartNotConfirmed", tableName: filename, bundle: .main, value: "The transmitter did not confirm the restart. Check the session start after it reconnects.", comment: "Anytime restart result")
    static let anytimeRestartNotConnected = NSLocalizedString("anytime.restartNotConnected", tableName: filename, bundle: .main, value: "Not sent: the transmitter is not connected.", comment: "Anytime restart result")
    static let anytimeRestartNoIdentity = NSLocalizedString("anytime.restartNoIdentity", tableName: filename, bundle: .main, value: "Not sent: this phone has no pairing data for this transmitter.", comment: "Anytime restart result")
    static let anytimeCalibrationNotSent = NSLocalizedString("anytime.calibrationNotSent", tableName: filename, bundle: .main, value: "Not sent: the transmitter was not reachable. Enter the value again.", comment: "Anytime calibration written into the transmitter: it could not be written")
    static let anytimeCalibrationUnanswered = NSLocalizedString("anytime.calibrationUnanswered", tableName: filename, bundle: .main, value: "The transmitter did not answer. It may still have taken the value.", comment: "Anytime calibration written into the transmitter: no reply")
    static let anytimeCalibrationNoReading = NSLocalizedString("anytime.calibrationNoReading", tableName: filename, bundle: .main, value: "Not sent: waiting for the first reading.", comment: "Anytime calibration refused before sending")
    static let anytimeCalibrationTooEarly = NSLocalizedString("anytime.calibrationTooEarly", tableName: filename, bundle: .main, value: "Not sent: calibration is possible 24 hours after the session starts.", comment: "Anytime calibration refused before sending")
    static let anytimeCalibrationUnstableTrend = NSLocalizedString("anytime.calibrationUnstableTrend", tableName: filename, bundle: .main, value: "Not sent: wait for a stable trend.", comment: "Anytime calibration refused before sending")
    static let anytimeCalibrationNoisy = NSLocalizedString("anytime.calibrationNoisy", tableName: filename, bundle: .main, value: "Not sent: the signal is too noisy.", comment: "Anytime calibration refused before sending")

    static func anytimeRestartResult(_ result: AnytimeRestartResult) -> String {
        switch result {
        case .accepted: return anytimeRestartAccepted
        case .refused: return anytimeRestartRefused
        case .notConfirmed: return anytimeRestartNotConfirmed
        case .notConnected: return anytimeRestartNotConnected
        case .noIdentity: return anytimeRestartNoIdentity
        }
    }

    /// Why a fingerstick entered for the transmitter is not known to be in it.
    static func anytimeCalibrationFailure(_ outcome: AnytimeSensorCalibration.Outcome) -> String {
        switch outcome {
        case .unanswered: return anytimeCalibrationUnanswered
        case .noReading: return anytimeCalibrationNoReading
        case .tooEarly: return anytimeCalibrationTooEarly
        case .unstableTrend: return anytimeCalibrationUnstableTrend
        case .noisy: return anytimeCalibrationNoisy
        case .queued, .sent, .accepted, .outOfRange, .notSent: return anytimeCalibrationNotSent
        }
    }

    static func anytimeProblem(_ problem: AnytimeLinkProblem) -> String {
        switch problem {
        case .linkLost: return anytimeProblemLinkLost
        case .notAnAnytime: return anytimeProblemNotAnAnytime
        case .unsupportedFamily: return anytimeProblemUnsupportedFamily
        case .handshakeStalled: return anytimeProblemHandshakeStalled
        case .protocolTimeout: return anytimeProblemProtocolTimeout
        case .checkMalformed: return anytimeProblemCheckMalformed
        case .lowBattery: return anytimeProblemLowBattery
        case .bindNeverStreamed: return anytimeProblemBindNeverStreamed
        case .noData: return anytimeProblemNoData
        case .historyFailed: return anytimeProblemHistoryFailed
        case .sensorRestarted: return anytimeProblemSensorRestarted
        }
    }
}

// MARK: - MQ / Glutec

extension Texts_BluetoothPeripheralView {

    static let mqScanNoticeTitle = NSLocalizedString("mq.scanNoticeTitle", tableName: filename, bundle: .main, value: "MQ / Glutec Sensor Connection", comment: "Title of the notice shown before scanning for an MQ / Glutec sensor")
    static let mqScanNoticeMessage = NSLocalizedString("mq.scanNoticeMessage", tableName: filename, bundle: .main, value: "This app connects directly to an MQ / Glutec transmitter over Bluetooth and does not use the manufacturer's online service. That service is what gives the official app the sensor's factory sensitivity, so here a value appears only after you enter that sensitivity or calibrate with a fingerstick.\n\nBefore scanning, close the manufacturer's app: a transmitter talks to one phone at a time. The MQ transmitters found nearby are listed with their name and signal strength, pick yours.\n\nScanning works only while this app is open. This driver has not been tried on a real sensor.", comment: "Notice shown before scanning for an MQ / Glutec sensor")
    static let mqSectionTitle = NSLocalizedString("mq.sectionTitle", tableName: filename, bundle: .main, value: "Glutec CGM", comment: "Device screen section title")
    static let mqSectionFooter = NSLocalizedString("mq.sectionFooter", tableName: filename, bundle: .main, value: "No value is shown until you enter the sensitivity below or calibrate with a fingerstick. Not yet tested on a real sensor; check readings with a meter.", comment: "Footer of the MQ section on the device screen")
    static let mqBluetoothName = NSLocalizedString("mq.bluetoothName", tableName: filename, bundle: .main, value: "Bluetooth name", comment: "MQ device screen row")
    static let mqSessionStart = NSLocalizedString("mq.sessionStart", tableName: filename, bundle: .main, value: "Session start", comment: "MQ device screen row")
    static let mqExpectedEnd = NSLocalizedString("mq.expectedEnd", tableName: filename, bundle: .main, value: "Expected end", comment: "MQ device screen row")
    static let mqPacketNumber = NSLocalizedString("mq.packetNumber", tableName: filename, bundle: .main, value: "Latest packet number", comment: "MQ device screen row")
    static let mqBattery = NSLocalizedString("mq.battery", tableName: filename, bundle: .main, value: "Battery (raw value)", comment: "MQ device screen row: the transmitter's raw battery byte, not a percentage")
    static let mqLastReading = NSLocalizedString("mq.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "MQ device screen row")
    static let mqWaitingForReading = NSLocalizedString("mq.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for a reading", comment: "MQ device screen row detail")
    static let mqCalculation = NSLocalizedString("mq.calculation", tableName: filename, bundle: .main, value: "Glucose calculation", comment: "MQ device screen row")
    static let mqCalculationNeedsInput = NSLocalizedString("mq.calculationNeedsInput", tableName: filename, bundle: .main, value: "Needs a sensitivity or a fingerstick", comment: "MQ device screen row detail")
    static let mqCalculationFromSensitivity = NSLocalizedString("mq.calculationFromSensitivity", tableName: filename, bundle: .main, value: "Slope comes from the sensitivity at packet 19", comment: "MQ device screen row detail")
    static let mqSlopeFormat = NSLocalizedString("mq.slopeFormat", tableName: filename, bundle: .main, value: "Slope %.2f", comment: "MQ device screen row detail. %.2f is the solved slope")
    static let mqLastLinkProblem = NSLocalizedString("mq.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "MQ device screen row")
    static let mqNoLinkProblem = NSLocalizedString("mq.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "MQ device screen row detail")
    static let mqProblemLinkLost = NSLocalizedString("mq.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "MQ link problem")
    static let mqProblemNotAnMQ = NSLocalizedString("mq.problemNotAnMQ", tableName: filename, bundle: .main, value: "Device is not an MQ transmitter", comment: "MQ link problem")
    static let mqProblemNotificationsFailed = NSLocalizedString("mq.problemNotificationsFailed", tableName: filename, bundle: .main, value: "Notifications could not be switched on", comment: "MQ link problem")
    static let mqProblemNoFramesAfterConnect = NSLocalizedString("mq.problemNoFramesAfterConnect", tableName: filename, bundle: .main, value: "Connected, but the transmitter sent nothing", comment: "MQ link problem")
    static let mqProblemLinkSilent = NSLocalizedString("mq.problemLinkSilent", tableName: filename, bundle: .main, value: "The transmitter went silent", comment: "MQ link problem")
    static let mqProblemNoGlucose = NSLocalizedString("mq.problemNoGlucose", tableName: filename, bundle: .main, value: "No glucose for a long time while connected", comment: "MQ link problem")
    static let mqProblemBeginWorkLoop = NSLocalizedString("mq.problemBeginWorkLoop", tableName: filename, bundle: .main, value: "The transmitter kept restarting its session", comment: "MQ link problem")
    static let mqProblemWriteFailed = NSLocalizedString("mq.problemWriteFailed", tableName: filename, bundle: .main, value: "A command could not be written", comment: "MQ link problem")
    static let mqInputsTitle = NSLocalizedString("mq.inputsTitle", tableName: filename, bundle: .main, value: "Algorithm inputs", comment: "Title of the section with the values the manufacturer's service would supply")
    static let mqInputsFooter = NSLocalizedString("mq.inputsFooter", tableName: filename, bundle: .main, value: "Change these only if you know the values for your sensor. A change discards the solved slope.", comment: "Footer of the MQ algorithm inputs section")
    static let mqSensitivity = NSLocalizedString("mq.sensitivity", tableName: filename, bundle: .main, value: "Sensitivity", comment: "MQ device screen row: the factory sensitivity of the sensor")
    static let mqSensitivityNotSet = NSLocalizedString("mq.sensitivityNotSet", tableName: filename, bundle: .main, value: "Not set", comment: "MQ device screen row detail")
    static let mqSensitivityMessage = NSLocalizedString("mq.sensitivityMessage", tableName: filename, bundle: .main, value: "The factory sensitivity of the sensor, for example 2.93: a value from 0.1 to 99.9. Leave empty to use a fingerstick instead. Choose the scale below too: a wrong scale gives values far off.", comment: "Explains the MQ sensitivity entry")
    static let mqSensitivityScale = NSLocalizedString("mq.sensitivityScale", tableName: filename, bundle: .main, value: "Sensitivity scale", comment: "MQ device screen row")
    static let mqSensitivityScaleMessage = NSLocalizedString("mq.sensitivityScaleMessage", tableName: filename, bundle: .main, value: "The manufacturer's service tells the official app whether the sensitivity is used as it is or multiplied by ten. Not knowing it means the sensitivity is not used.", comment: "Explains the MQ sensitivity scale choice")
    static let mqScaleUnknown = NSLocalizedString("mq.scaleUnknown", tableName: filename, bundle: .main, value: "Not known", comment: "MQ sensitivity scale choice")
    static let mqScaleAsEntered = NSLocalizedString("mq.scaleAsEntered", tableName: filename, bundle: .main, value: "Use as entered", comment: "MQ sensitivity scale choice")
    static let mqScaleTimesTen = NSLocalizedString("mq.scaleTimesTen", tableName: filename, bundle: .main, value: "Multiply by ten", comment: "MQ sensitivity scale choice")
    static let mqAlgorithmVersion = NSLocalizedString("mq.algorithmVersion", tableName: filename, bundle: .main, value: "Algorithm version", comment: "MQ device screen row")
    static let mqAlgorithmVersionFormat = NSLocalizedString("mq.algorithmVersionFormat", tableName: filename, bundle: .main, value: "Version %d", comment: "MQ algorithm version choice. %d is the version number")
    static let mqPackages = NSLocalizedString("mq.packages", tableName: filename, bundle: .main, value: "Packages per session", comment: "MQ device screen row")
    static let mqPackagesMessage = NSLocalizedString("mq.packagesMessage", tableName: filename, bundle: .main, value: "A whole number from 1 to 2000, the number of data packages the manufacturer expects in a session.", comment: "Explains the MQ packages entry")
    static let mqMultiplier = NSLocalizedString("mq.multiplier", tableName: filename, bundle: .main, value: "Multiplier", comment: "MQ device screen row")
    static let mqMultiplierMessage = NSLocalizedString("mq.multiplierMessage", tableName: filename, bundle: .main, value: "A number from 0.5 to 3, the factor the manufacturer applies to the sensor current at the start of a session.", comment: "Explains the MQ multiplier entry")
    static let mqReset = NSLocalizedString("mq.reset", tableName: filename, bundle: .main, value: "Reset transmitter", comment: "MQ device screen row")
    static let mqResetConfirmTitle = NSLocalizedString("mq.resetConfirmTitle", tableName: filename, bundle: .main, value: "Reset the transmitter?", comment: "Confirmation title before resetting an MQ transmitter")
    static let mqResetConfirmMessage = NSLocalizedString("mq.resetConfirmMessage", tableName: filename, bundle: .main, value: "This sends a reset command to the transmitter and forgets the current session here. Continue only if you intend to start a new session.", comment: "Confirmation message before resetting an MQ transmitter")
    static let mqResetSent = NSLocalizedString("mq.resetSent", tableName: filename, bundle: .main, value: "The reset command was sent. The transmitter starts a new session.", comment: "Result of the MQ reset")
    static let mqResetNotSent = NSLocalizedString("mq.resetNotSent", tableName: filename, bundle: .main, value: "The reset command could not be sent. The transmitter must be connected.", comment: "Result of the MQ reset")

    static func mqProblem(_ problem: MQLinkProblem) -> String {
        switch problem {
        case .linkLost: return mqProblemLinkLost
        case .notAnMQ: return mqProblemNotAnMQ
        case .notificationsFailed: return mqProblemNotificationsFailed
        case .noFramesAfterConnect: return mqProblemNoFramesAfterConnect
        case .linkSilent: return mqProblemLinkSilent
        case .noGlucose: return mqProblemNoGlucose
        case .beginWorkLoop: return mqProblemBeginWorkLoop
        case .writeFailed: return mqProblemWriteFailed
        }
    }

    static func mqSensitivityScaleTitle(_ scale: MQSensitivityScale) -> String {
        switch scale {
        case .unknown: return mqScaleUnknown
        case .asEntered: return mqScaleAsEntered
        case .timesTen: return mqScaleTimesTen
        }
    }
}

// MARK: - Ottai

extension Texts_BluetoothPeripheralView {

    static let ottaiScanNoticeTitle = NSLocalizedString("ottai.scanNoticeTitle", tableName: filename, bundle: .main, value: "Ottai Sensor Connection", comment: "Title of the notice shown before scanning for an Ottai sensor")
    static let ottaiScanNoticeMessage = NSLocalizedString("ottai.scanNoticeMessage", tableName: filename, bundle: .main, value: "This app connects directly to an Ottai sensor over Bluetooth and never contacts the manufacturer's online service. That service is what issues the keys and the glucose coefficients of a sensor, so they must be imported first (see the sensor material section on this screen). The Ottai sensors found nearby are listed with their signal strength, pick yours. A sensor whose signature does not match the imported material is rejected.\n\nBefore scanning, close the manufacturer's app: a sensor talks to one phone at a time. A new sensor that is not activated yet can be activated from its device screen once it is added.\n\nScanning works only while this app is open. This driver has not been tried on a real sensor.", comment: "Notice shown before scanning for an Ottai sensor")
    static let ottaiMaterialSectionTitle = NSLocalizedString("ottai.materialSectionTitle", tableName: filename, bundle: .main, value: "Sensor material", comment: "Title of the section with the imported Ottai sensor keys and coefficients")
    static let ottaiMaterialAddFooter = NSLocalizedString("ottai.materialAddFooter", tableName: filename, bundle: .main, value: "Copy the sensor material (the JSON that JugglucoNG exports), then tap Import. Scanning needs it.", comment: "Footer of the sensor material section while adding an Ottai sensor")
    static let ottaiMaterialRow = NSLocalizedString("ottai.materialRow", tableName: filename, bundle: .main, value: "Sensor material", comment: "Ottai device screen row")
    static let ottaiMaterialMissing = NSLocalizedString("ottai.materialMissing", tableName: filename, bundle: .main, value: "Not imported", comment: "Ottai device screen row detail")
    static let ottaiMaterialImportedFormat = NSLocalizedString("ottai.materialImportedFormat", tableName: filename, bundle: .main, value: "Imported for sensor %@", comment: "Ottai device screen row detail. %@ is the sensor id")
    static let ottaiMaterialImport = NSLocalizedString("ottai.materialImport", tableName: filename, bundle: .main, value: "Import from clipboard", comment: "Ottai device screen row")
    static let ottaiMaterialRemove = NSLocalizedString("ottai.materialRemove", tableName: filename, bundle: .main, value: "Remove sensor material", comment: "Ottai device screen row")
    static let ottaiRemoveConfirmTitle = NSLocalizedString("ottai.removeConfirmTitle", tableName: filename, bundle: .main, value: "Remove the sensor material?", comment: "Confirmation title before removing the Ottai sensor material")
    static let ottaiRemoveConfirmMessage = NSLocalizedString("ottai.removeConfirmMessage", tableName: filename, bundle: .main, value: "The keys and coefficients are deleted from this device. The sensor is not followed until the material is imported again.", comment: "Confirmation message before removing the Ottai sensor material")
    static let ottaiImportTitle = NSLocalizedString("ottai.importTitle", tableName: filename, bundle: .main, value: "Import sensor material", comment: "Title of the result of importing Ottai sensor material")
    static let ottaiImportClipboardEmpty = NSLocalizedString("ottai.importClipboardEmpty", tableName: filename, bundle: .main, value: "The clipboard holds no text. Copy the sensor material JSON first.", comment: "Ottai material import result")
    static let ottaiImportNotJson = NSLocalizedString("ottai.importNotJson", tableName: filename, bundle: .main, value: "The clipboard does not hold sensor material in JSON form.", comment: "Ottai material import result")
    static let ottaiImportMissingSensorId = NSLocalizedString("ottai.importMissingSensorId", tableName: filename, bundle: .main, value: "The material has no sensor id.", comment: "Ottai material import result")
    static let ottaiImportSensorIdNotTwelveHex = NSLocalizedString("ottai.importSensorIdNotTwelveHex", tableName: filename, bundle: .main, value: "The sensor id is not 12 hexadecimal digits, so the sensor could not be recognised by it.", comment: "Ottai material import result")
    static let ottaiImportInvalidKeys = NSLocalizedString("ottai.importInvalidKeys", tableName: filename, bundle: .main, value: "The material has no valid authentication keys.", comment: "Ottai material import result")
    static let ottaiImportSaveFailed = NSLocalizedString("ottai.importSaveFailed", tableName: filename, bundle: .main, value: "The material could not be saved to the Keychain of this device.", comment: "Ottai material import result")
    static let ottaiImportDoneAdding = NSLocalizedString("ottai.importDoneAdding", tableName: filename, bundle: .main, value: "The sensor material was imported. Now scan for the sensor.", comment: "Ottai material import result while adding a sensor")
    static let ottaiImportDoneDevice = NSLocalizedString("ottai.importDoneDevice", tableName: filename, bundle: .main, value: "The sensor material was imported. The connection restarts.", comment: "Ottai material import result on the device screen")
    static let ottaiImportNoExpression = NSLocalizedString("ottai.importNoExpression", tableName: filename, bundle: .main, value: " It has no glucose expression or recognised coefficients, so no reading can be calculated from it.", comment: "Added to the Ottai material import result when the material cannot give a glucose value")
    static let ottaiScanNeedsMaterial = NSLocalizedString("ottai.scanNeedsMaterial", tableName: filename, bundle: .main, value: "Import the sensor material first. Without the keys of the sensor the connection cannot be made.", comment: "Shown when scanning for an Ottai sensor is tried without imported material")
    static let ottaiSectionTitle = NSLocalizedString("ottai.sectionTitle", tableName: filename, bundle: .main, value: "Ottai CGM", comment: "Device screen section title")
    static let ottaiBluetoothName = NSLocalizedString("ottai.bluetoothName", tableName: filename, bundle: .main, value: "Bluetooth name", comment: "Ottai device screen row")
    static let ottaiSessionStart = NSLocalizedString("ottai.sessionStart", tableName: filename, bundle: .main, value: "Session start", comment: "Ottai device screen row")
    static let ottaiExpectedEnd = NSLocalizedString("ottai.expectedEnd", tableName: filename, bundle: .main, value: "Expected end", comment: "Ottai device screen row")
    static let ottaiLifetimeFromSensor = NSLocalizedString("ottai.lifetimeFromSensor", tableName: filename, bundle: .main, value: "Lifetime reported by the sensor", comment: "Ottai device screen row")
    static let ottaiDaysFormat = NSLocalizedString("ottai.daysFormat", tableName: filename, bundle: .main, value: "%.1f days", comment: "Ottai device screen row detail. %.1f is a number of days")
    static let ottaiSensorState = NSLocalizedString("ottai.sensorState", tableName: filename, bundle: .main, value: "Sensor state", comment: "Ottai device screen row")
    static let ottaiStateUnknown = NSLocalizedString("ottai.stateUnknown", tableName: filename, bundle: .main, value: "Not read yet", comment: "Ottai sensor state")
    static let ottaiStateNotActivated = NSLocalizedString("ottai.stateNotActivated", tableName: filename, bundle: .main, value: "Not activated", comment: "Ottai sensor state")
    static let ottaiStateRunning = NSLocalizedString("ottai.stateRunning", tableName: filename, bundle: .main, value: "Running", comment: "Ottai sensor state")
    static let ottaiStateEnded = NSLocalizedString("ottai.stateEnded", tableName: filename, bundle: .main, value: "Ended", comment: "Ottai sensor state")
    static let ottaiLastReading = NSLocalizedString("ottai.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "Ottai device screen row")
    static let ottaiWaitingForReading = NSLocalizedString("ottai.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for a reading", comment: "Ottai device screen row detail")
    static let ottaiTemperature = NSLocalizedString("ottai.temperature", tableName: filename, bundle: .main, value: "Sensor temperature", comment: "Ottai device screen row")
    static let ottaiTemperatureFormat = NSLocalizedString("ottai.temperatureFormat", tableName: filename, bundle: .main, value: "%.1f °C", comment: "Ottai device screen row detail. %.1f is a temperature in degrees Celsius")
    static let ottaiLastLinkProblem = NSLocalizedString("ottai.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "Ottai device screen row")
    static let ottaiNoLinkProblem = NSLocalizedString("ottai.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "Ottai device screen row detail")
    static let ottaiProblemLinkLost = NSLocalizedString("ottai.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "Ottai link problem")
    static let ottaiProblemNotAnOttai = NSLocalizedString("ottai.problemNotAnOttai", tableName: filename, bundle: .main, value: "Device is not an Ottai sensor", comment: "Ottai link problem")
    static let ottaiProblemNoMaterial = NSLocalizedString("ottai.problemNoMaterial", tableName: filename, bundle: .main, value: "No sensor material imported", comment: "Ottai link problem")
    static let ottaiProblemSensorNotMatching = NSLocalizedString("ottai.problemSensorNotMatching", tableName: filename, bundle: .main, value: "The sensor does not match the imported material", comment: "Ottai link problem")
    static let ottaiProblemSignatureMismatch = NSLocalizedString("ottai.problemSignatureMismatch", tableName: filename, bundle: .main, value: "The sensor's signature did not match this time", comment: "Ottai link problem")
    static let ottaiProblemNotificationsFailed = NSLocalizedString("ottai.problemNotificationsFailed", tableName: filename, bundle: .main, value: "Notifications could not be switched on", comment: "Ottai link problem")
    static let ottaiProblemSetupTimeout = NSLocalizedString("ottai.problemSetupTimeout", tableName: filename, bundle: .main, value: "The sensor did not finish the connection setup", comment: "Ottai link problem")
    static let ottaiProblemReadFailed = NSLocalizedString("ottai.problemReadFailed", tableName: filename, bundle: .main, value: "A value could not be read from the sensor", comment: "Ottai link problem")
    static let ottaiProblemAuthRejected = NSLocalizedString("ottai.problemAuthRejected", tableName: filename, bundle: .main, value: "The sensor rejected the handshake", comment: "Ottai link problem")
    static let ottaiProblemSessionKeyFailed = NSLocalizedString("ottai.problemSessionKeyFailed", tableName: filename, bundle: .main, value: "The session key could not be derived", comment: "Ottai link problem")
    static let ottaiProblemSensorNotActivated = NSLocalizedString("ottai.problemSensorNotActivated", tableName: filename, bundle: .main, value: "The sensor is not activated", comment: "Ottai link problem")
    static let ottaiProblemSensorEnded = NSLocalizedString("ottai.problemSensorEnded", tableName: filename, bundle: .main, value: "The sensor session has ended", comment: "Ottai link problem")
    static let ottaiProblemCommandStatusUnreadable = NSLocalizedString("ottai.problemCommandStatusUnreadable", tableName: filename, bundle: .main, value: "The sensor state could not be read", comment: "Ottai link problem")
    static let ottaiProblemLinkSilent = NSLocalizedString("ottai.problemLinkSilent", tableName: filename, bundle: .main, value: "The sensor went silent", comment: "Ottai link problem")
    static let ottaiProblemNoReadings = NSLocalizedString("ottai.problemNoReadings", tableName: filename, bundle: .main, value: "Connected, but no reading for a long time", comment: "Ottai link problem")
    static let ottaiProblemFrameNotDecryptable = NSLocalizedString("ottai.problemFrameNotDecryptable", tableName: filename, bundle: .main, value: "Data frames could not be decrypted", comment: "Ottai link problem")
    static let ottaiProblemNoExpression = NSLocalizedString("ottai.problemNoExpression", tableName: filename, bundle: .main, value: "The material has no usable glucose expression", comment: "Ottai link problem")
    static let ottaiProblemStaleSessionKey = NSLocalizedString("ottai.problemStaleSessionKey", tableName: filename, bundle: .main, value: "Unreadable data: another app may be using the sensor", comment: "Ottai link problem")

    static let ottaiActivate = NSLocalizedString("ottai.activate", tableName: filename, bundle: .main, value: "Activate the new sensor", comment: "Ottai device screen row")
    static let ottaiActivateConfirmTitle = NSLocalizedString("ottai.activateConfirmTitle", tableName: filename, bundle: .main, value: "Activate this sensor?", comment: "Confirmation title before activating an Ottai sensor")
    static let ottaiActivateConfirmMessage = NSLocalizedString("ottai.activateConfirmMessage", tableName: filename, bundle: .main, value: "This starts the sensor's life and cannot be undone. Activate only a new sensor that is already applied and that you will follow with this app, not with the manufacturer's app. Keep the phone next to it until the activation is confirmed. This driver has not been tried on a real sensor.", comment: "Confirmation message before activating an Ottai sensor")
    static let ottaiActivateConfirmButton = NSLocalizedString("ottai.activateConfirmButton", tableName: filename, bundle: .main, value: "Activate", comment: "Button that activates an Ottai sensor")
    static let ottaiActivationRow = NSLocalizedString("ottai.activationRow", tableName: filename, bundle: .main, value: "Activation", comment: "Ottai device screen row")
    static let ottaiActivationWaiting = NSLocalizedString("ottai.activationWaiting", tableName: filename, bundle: .main, value: "Waiting for the sensor", comment: "Ottai activation status")
    static let ottaiActivationWriting = NSLocalizedString("ottai.activationWriting", tableName: filename, bundle: .main, value: "Activating", comment: "Ottai activation status")
    static let ottaiActivationConfirming = NSLocalizedString("ottai.activationConfirming", tableName: filename, bundle: .main, value: "Waiting for the sensor to confirm", comment: "Ottai activation status")
    static let ottaiActivationDone = NSLocalizedString("ottai.activationDone", tableName: filename, bundle: .main, value: "Activated, the first reading comes after 10 minutes", comment: "Ottai activation status")
    static let ottaiActivationNoMaterial = NSLocalizedString("ottai.activationNoMaterial", tableName: filename, bundle: .main, value: "Not activated: import the sensor material first", comment: "Ottai activation status")
    static let ottaiActivationNoExpression = NSLocalizedString("ottai.activationNoExpression", tableName: filename, bundle: .main, value: "Not activated: the material cannot give glucose values", comment: "Ottai activation status")
    static let ottaiActivationNotAnswered = NSLocalizedString("ottai.activationNotAnswered", tableName: filename, bundle: .main, value: "Not activated: the sensor did not answer in time", comment: "Ottai activation status")
    static let ottaiActivationLinkLost = NSLocalizedString("ottai.activationLinkLost", tableName: filename, bundle: .main, value: "Not activated: the connection was lost", comment: "Ottai activation status")
    static let ottaiActivationMissing = NSLocalizedString("ottai.activationMissing", tableName: filename, bundle: .main, value: "Not activated: the sensor lacks a setting the activation needs", comment: "Ottai activation status")
    static let ottaiActivationWriteRefused = NSLocalizedString("ottai.activationWriteRefused", tableName: filename, bundle: .main, value: "Not activated: the sensor refused a setting", comment: "Ottai activation status")
    static let ottaiActivationLifetimeRefused = NSLocalizedString("ottai.activationLifetimeRefused", tableName: filename, bundle: .main, value: "Not activated: the sensor refused every lifetime", comment: "Ottai activation status")
    static let ottaiActivationNotConfirmed = NSLocalizedString("ottai.activationNotConfirmed", tableName: filename, bundle: .main, value: "The sensor did not confirm the activation", comment: "Ottai activation status")
    static let ottaiNfcWake = NSLocalizedString("ottai.nfcWake", tableName: filename, bundle: .main, value: "Wake the sensor with NFC", comment: "Ottai row that opens an NFC session")
    static let ottaiNfcWakeHold = NSLocalizedString("ottai.nfcWakeHold", tableName: filename, bundle: .main, value: "Hold the top of the iPhone to the sensor.", comment: "Message of the NFC sheet that wakes an Ottai sensor")
    static let ottaiNfcWakeDone = NSLocalizedString("ottai.nfcWakeDone", tableName: filename, bundle: .main, value: "Sensor detected.", comment: "Message of the NFC sheet after it found an Ottai sensor")

    static func ottaiActivationStatusText(_ status: OttaiActivationStatus) -> String {
        switch status {
        case .waitingForSensor: return ottaiActivationWaiting
        case .writing: return ottaiActivationWriting
        case .confirming: return ottaiActivationConfirming
        case .activated: return ottaiActivationDone
        case .failed(.noMaterial): return ottaiActivationNoMaterial
        case .failed(.noExpression): return ottaiActivationNoExpression
        case .failed(.notAnswered): return ottaiActivationNotAnswered
        case .failed(.linkLost): return ottaiActivationLinkLost
        case .failed(.missingCharacteristic): return ottaiActivationMissing
        case .failed(.writeRefused): return ottaiActivationWriteRefused
        case .failed(.lifetimeRefused): return ottaiActivationLifetimeRefused
        case .failed(.notConfirmed): return ottaiActivationNotConfirmed
        }
    }

    static func ottaiProblem(_ problem: OttaiLinkProblem) -> String {
        switch problem {
        case .linkLost: return ottaiProblemLinkLost
        case .notAnOttai: return ottaiProblemNotAnOttai
        case .noMaterial: return ottaiProblemNoMaterial
        case .sensorNotMatching: return ottaiProblemSensorNotMatching
        case .signatureMismatch: return ottaiProblemSignatureMismatch
        case .notificationsFailed: return ottaiProblemNotificationsFailed
        case .setupTimeout: return ottaiProblemSetupTimeout
        case .readFailed: return ottaiProblemReadFailed
        case .authRejected: return ottaiProblemAuthRejected
        case .sessionKeyFailed: return ottaiProblemSessionKeyFailed
        case .sensorNotActivated: return ottaiProblemSensorNotActivated
        case .sensorEnded: return ottaiProblemSensorEnded
        case .commandStatusUnreadable: return ottaiProblemCommandStatusUnreadable
        case .linkSilent: return ottaiProblemLinkSilent
        case .noReadings: return ottaiProblemNoReadings
        case .frameNotDecryptable: return ottaiProblemFrameNotDecryptable
        case .noExpression: return ottaiProblemNoExpression
        case .staleSessionKey: return ottaiProblemStaleSessionKey
        }
    }

    /// The sensor's command status: 0 to 2 not activated, 3 running, 4 and more ended, -1 not read yet.
    static func ottaiSensorStateText(commandStatus: Int) -> String {
        if commandStatus < 0 { return ottaiStateUnknown }
        if OttaiConstants.commandNeedsActivation(commandStatus) { return ottaiStateNotActivated }
        if commandStatus >= 4 { return ottaiStateEnded }
        return ottaiStateRunning
    }

    static func ottaiImportFailure(_ failure: OttaiMaterials.ImportFailure) -> String {
        switch failure {
        case .notJson: return ottaiImportNotJson
        case .missingSensorId: return ottaiImportMissingSensorId
        case .sensorIdNotTwelveHex: return ottaiImportSensorIdNotTwelveHex
        case .invalidKeys: return ottaiImportInvalidKeys
        }
    }
}

// MARK: - CareSens Air

extension Texts_BluetoothPeripheralView {

    static let caresensAirScanNoticeTitle = NSLocalizedString("caresensair.scanNoticeTitle", tableName: filename, bundle: .main, value: "CareSens Air Connection", comment: "Title of the notice shown before scanning for a CareSens Air transmitter")
    static let caresensAirScanNoticeMessage = NSLocalizedString("caresensair.scanNoticeMessage", tableName: filename, bundle: .main, value: "This app connects directly to a CareSens Air transmitter over Bluetooth and never contacts the manufacturer's online service. Glucose is calculated in this app from the sensor's raw signal with the open calibration engine of JugglucoNG, so it can differ from the manufacturer's app.\n\nBefore scanning, close the manufacturer's app: a transmitter talks to one phone at a time. The first connection makes iOS ask for the transmitter's PIN in a system dialog: type the 6-character PIN printed on the sensor box and tap Pair. The CareSens Air transmitters found nearby are listed with their name and signal strength, pick yours.\n\nScanning works only while this app is open. This driver has not been tried on a real sensor.", comment: "Notice shown before scanning for a CareSens Air transmitter")
    static let caresensAirSectionTitle = NSLocalizedString("caresensair.sectionTitle", tableName: filename, bundle: .main, value: "CareSens Air", comment: "Device screen section title")
    static let caresensAirBluetoothName = NSLocalizedString("caresensair.bluetoothName", tableName: filename, bundle: .main, value: "Bluetooth name", comment: "CareSens Air device screen row")
    static let caresensAirSerial = NSLocalizedString("caresensair.serial", tableName: filename, bundle: .main, value: "Transmitter serial", comment: "CareSens Air device screen row")
    static let caresensAirFirmware = NSLocalizedString("caresensair.firmware", tableName: filename, bundle: .main, value: "Firmware", comment: "CareSens Air device screen row")
    static let caresensAirSensorId = NSLocalizedString("caresensair.sensorId", tableName: filename, bundle: .main, value: "Sensor ID", comment: "CareSens Air device screen row")
    static let caresensAirLot = NSLocalizedString("caresensair.lot", tableName: filename, bundle: .main, value: "Sensor lot", comment: "CareSens Air device screen row")
    static let caresensAirExpiry = NSLocalizedString("caresensair.expiry", tableName: filename, bundle: .main, value: "Sensor expiry", comment: "CareSens Air device screen row: the expiry date printed in the factory data")
    static let caresensAirSessionStart = NSLocalizedString("caresensair.sessionStart", tableName: filename, bundle: .main, value: "Session start", comment: "CareSens Air device screen row")
    static let caresensAirRegistration = NSLocalizedString("caresensair.registration", tableName: filename, bundle: .main, value: "Registration", comment: "CareSens Air device screen row")
    static let caresensAirRegistrationAccepted = NSLocalizedString("caresensair.registrationAccepted", tableName: filename, bundle: .main, value: "This phone is registered", comment: "CareSens Air device screen row detail")
    static let caresensAirRegistrationRefusedDetail = NSLocalizedString("caresensair.registrationRefusedDetail", tableName: filename, bundle: .main, value: "Refused: the transmitter belongs to another app", comment: "CareSens Air device screen row detail")
    static let caresensAirRegistrationNotYet = NSLocalizedString("caresensair.registrationNotYet", tableName: filename, bundle: .main, value: "Not registered yet", comment: "CareSens Air device screen row detail")
    static let caresensAirBattery = NSLocalizedString("caresensair.battery", tableName: filename, bundle: .main, value: "Battery (raw value)", comment: "CareSens Air device screen row: the transmitter's raw battery value, not a percentage")
    static let caresensAirLastReading = NSLocalizedString("caresensair.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "CareSens Air device screen row")
    static let caresensAirWaitingForReading = NSLocalizedString("caresensair.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for a reading", comment: "CareSens Air device screen row detail")
    static let caresensAirMissingHistory = NSLocalizedString("caresensair.missingHistory", tableName: filename, bundle: .main, value: "Missing records", comment: "CareSens Air device screen row")
    static let caresensAirMissingHistoryFormat = NSLocalizedString("caresensair.missingHistoryFormat", tableName: filename, bundle: .main, value: "Records %d to %d could not be recovered", comment: "CareSens Air device screen row detail. The two numbers are the first and last missing record numbers")
    static let caresensAirNoMissingHistory = NSLocalizedString("caresensair.noMissingHistory", tableName: filename, bundle: .main, value: "None", comment: "CareSens Air device screen row detail")
    static let caresensAirLastLinkProblem = NSLocalizedString("caresensair.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "CareSens Air device screen row")
    static let caresensAirNoLinkProblem = NSLocalizedString("caresensair.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "CareSens Air device screen row detail")
    static let caresensAirProblemLinkLost = NSLocalizedString("caresensair.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "CareSens Air link problem")
    static let caresensAirProblemNotACareSensAir = NSLocalizedString("caresensair.problemNotACareSensAir", tableName: filename, bundle: .main, value: "Device is not a CareSens Air transmitter", comment: "CareSens Air link problem")
    static let caresensAirProblemSerialUnreadable = NSLocalizedString("caresensair.problemSerialUnreadable", tableName: filename, bundle: .main, value: "The transmitter serial could not be read", comment: "CareSens Air link problem")
    static let caresensAirProblemRegistrationRefused = NSLocalizedString("caresensair.problemRegistrationRefused", tableName: filename, bundle: .main, value: "The transmitter refused the registration: another app is registered", comment: "CareSens Air link problem")
    static let caresensAirProblemPairingNotCompleted = NSLocalizedString("caresensair.problemPairingNotCompleted", tableName: filename, bundle: .main, value: "Pairing was not completed: the PIN is missing or wrong", comment: "CareSens Air link problem")
    static let caresensAirProblemAuthenticationFailed = NSLocalizedString("caresensair.problemAuthenticationFailed", tableName: filename, bundle: .main, value: "Authentication was refused", comment: "CareSens Air link problem")
    static let caresensAirProblemTransmitterEnded = NSLocalizedString("caresensair.problemTransmitterEnded", tableName: filename, bundle: .main, value: "The transmitter ended the exchange early", comment: "CareSens Air link problem")
    static let caresensAirProblemTransmitterReset = NSLocalizedString("caresensair.problemTransmitterReset", tableName: filename, bundle: .main, value: "The transmitter reported a reset", comment: "CareSens Air link problem")
    static let caresensAirProblemFactoryTransfer = NSLocalizedString("caresensair.problemFactoryTransfer", tableName: filename, bundle: .main, value: "The factory calibration data could not be read", comment: "CareSens Air link problem")
    static let caresensAirProblemTimedOut = NSLocalizedString("caresensair.problemTimedOut", tableName: filename, bundle: .main, value: "The transmitter did not answer in time", comment: "CareSens Air link problem")
    static let caresensAirProblemWriteFailed = NSLocalizedString("caresensair.problemWriteFailed", tableName: filename, bundle: .main, value: "A command could not be written", comment: "CareSens Air link problem")
    static let caresensAirProblemCalculationFailed = NSLocalizedString("caresensair.problemCalculationFailed", tableName: filename, bundle: .main, value: "The glucose calculation failed", comment: "CareSens Air link problem")
    static let caresensAirProblemStorageFailed = NSLocalizedString("caresensair.problemStorageFailed", tableName: filename, bundle: .main, value: "The record journal could not be saved", comment: "CareSens Air link problem")
    static let caresensAirProblemRecordGap = NSLocalizedString("caresensair.problemRecordGap", tableName: filename, bundle: .main, value: "Some records are missing and could not be fetched", comment: "CareSens Air link problem")
    static let caresensAirProblemSequenceMayHaveReset = NSLocalizedString("caresensair.problemSequenceMayHaveReset", tableName: filename, bundle: .main, value: "A newer reading arrived with an old record number: the transmitter's counter may have restarted", comment: "CareSens Air link problem")

    static func caresensAirProblem(_ problem: CareSensAirLinkProblem) -> String {
        switch problem {
        case .linkLost: return caresensAirProblemLinkLost
        case .notACareSensAir: return caresensAirProblemNotACareSensAir
        case .serialUnreadable: return caresensAirProblemSerialUnreadable
        case .registrationRefused: return caresensAirProblemRegistrationRefused
        case .pairingNotCompleted: return caresensAirProblemPairingNotCompleted
        case .authenticationFailed: return caresensAirProblemAuthenticationFailed
        case .transmitterEnded: return caresensAirProblemTransmitterEnded
        case .transmitterReset: return caresensAirProblemTransmitterReset
        case .factoryTransfer: return caresensAirProblemFactoryTransfer
        case .timedOut: return caresensAirProblemTimedOut
        case .writeFailed: return caresensAirProblemWriteFailed
        case .calculationFailed: return caresensAirProblemCalculationFailed
        case .storageFailed: return caresensAirProblemStorageFailed
        case .recordGap: return caresensAirProblemRecordGap
        case .sequenceMayHaveReset: return caresensAirProblemSequenceMayHaveReset
        }
    }
}

// MARK: - Accu-Chek SmartGuide

extension Texts_BluetoothPeripheralView {

    static let smartGuideScanNoticeTitle = NSLocalizedString("smartguide.scanNoticeTitle", tableName: filename, bundle: .main, value: "Accu-Chek SmartGuide Connection", comment: "Title of the notice shown before scanning for an Accu-Chek SmartGuide sensor")
    static let smartGuideScanNoticeMessage = NSLocalizedString("smartguide.scanNoticeMessage", tableName: filename, bundle: .main, value: "This app connects directly to an Accu-Chek SmartGuide sensor over Bluetooth, as xDrip+ does, and never contacts the manufacturer's online service. Glucose is the value the sensor itself reports.\n\nBefore scanning, close the manufacturer's app: a sensor talks to one phone at a time. The first connection makes iOS ask for the sensor's PIN in a system dialog: type the 6-digit PIN and tap Pair. Every device that advertises the standard Bluetooth glucose service is listed with its name and signal strength, pick your sensor.\n\nThe sensor sends a reading every 5 minutes while the connection is up; readings missed while the app was not connected are asked for afterwards (up to 8 hours back).\n\nScanning works only while this app is open. This driver has not been tried on a real sensor.", comment: "Notice shown before scanning for an Accu-Chek SmartGuide sensor")
    static let smartGuideSectionTitle = NSLocalizedString("smartguide.sectionTitle", tableName: filename, bundle: .main, value: "Accu-Chek SmartGuide", comment: "Device screen section title")
    static let smartGuideSectionFooter = NSLocalizedString("smartguide.sectionFooter", tableName: filename, bundle: .main, value: "A fingerstick you enter is written to the sensor itself. Not yet tested on a real sensor; check readings with a meter.", comment: "Footer of the SmartGuide section on the device screen")
    static let smartGuideBluetoothName = NSLocalizedString("smartguide.bluetoothName", tableName: filename, bundle: .main, value: "Bluetooth name", comment: "SmartGuide device screen row")
    static let smartGuideSerial = NSLocalizedString("smartguide.serial", tableName: filename, bundle: .main, value: "Sensor serial", comment: "SmartGuide device screen row")
    static let smartGuideModel = NSLocalizedString("smartguide.model", tableName: filename, bundle: .main, value: "Model", comment: "SmartGuide device screen row")
    static let smartGuideManufacturer = NSLocalizedString("smartguide.manufacturer", tableName: filename, bundle: .main, value: "Manufacturer", comment: "SmartGuide device screen row")
    static let smartGuideFirmware = NSLocalizedString("smartguide.firmware", tableName: filename, bundle: .main, value: "Firmware", comment: "SmartGuide device screen row")
    static let smartGuideHardware = NSLocalizedString("smartguide.hardware", tableName: filename, bundle: .main, value: "Hardware revision", comment: "SmartGuide device screen row")
    static let smartGuideSessionStart = NSLocalizedString("smartguide.sessionStart", tableName: filename, bundle: .main, value: "Session start", comment: "SmartGuide device screen row")
    static let smartGuideSessionLabel = NSLocalizedString("smartguide.sessionLabel", tableName: filename, bundle: .main, value: "Session start held by the sensor", comment: "SmartGuide device screen row")
    static let smartGuideSessionLength = NSLocalizedString("smartguide.sessionLength", tableName: filename, bundle: .main, value: "Session length", comment: "SmartGuide device screen row")
    static let smartGuideReportingPeriod = NSLocalizedString("smartguide.reportingPeriod", tableName: filename, bundle: .main, value: "Reporting period", comment: "SmartGuide device screen row")
    static let smartGuideLastReading = NSLocalizedString("smartguide.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "SmartGuide device screen row")
    static let smartGuideTrend = NSLocalizedString("smartguide.trend", tableName: filename, bundle: .main, value: "Trend reported by the sensor", comment: "SmartGuide device screen row")
    static let smartGuideQuality = NSLocalizedString("smartguide.quality", tableName: filename, bundle: .main, value: "Signal quality", comment: "SmartGuide device screen row")
    static let smartGuideSensorStatus = NSLocalizedString("smartguide.sensorStatus", tableName: filename, bundle: .main, value: "Sensor status", comment: "SmartGuide device screen row")
    static let smartGuideCalibration = NSLocalizedString("smartguide.calibration", tableName: filename, bundle: .main, value: "Last fingerstick sent", comment: "SmartGuide device screen row")
    static let smartGuideLastBackfill = NSLocalizedString("smartguide.lastBackfill", tableName: filename, bundle: .main, value: "Last history request", comment: "SmartGuide device screen row")
    static let smartGuideFaultRecords = NSLocalizedString("smartguide.faultRecords", tableName: filename, bundle: .main, value: "Records withheld as sensor fault", comment: "SmartGuide device screen row")
    static let smartGuideLastLinkProblem = NSLocalizedString("smartguide.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "SmartGuide device screen row")
    static let smartGuideWaitingForReading = NSLocalizedString("smartguide.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for a reading", comment: "SmartGuide device screen row detail")
    static let smartGuideNoLinkProblem = NSLocalizedString("smartguide.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "SmartGuide device screen row detail")
    static let smartGuideNoStatus = NSLocalizedString("smartguide.noStatus", tableName: filename, bundle: .main, value: "No warnings", comment: "SmartGuide device screen row detail: the sensor reports no status flag")
    static let smartGuideNoBackfill = NSLocalizedString("smartguide.noBackfill", tableName: filename, bundle: .main, value: "None yet", comment: "SmartGuide device screen row detail")
    static let smartGuideSessionHoursFormat = NSLocalizedString("smartguide.sessionHoursFormat", tableName: filename, bundle: .main, value: "%d hours", comment: "SmartGuide session length. The number is hours")
    static let smartGuidePeriodFormat = NSLocalizedString("smartguide.periodFormat", tableName: filename, bundle: .main, value: "%d minutes", comment: "SmartGuide reporting period. The number is minutes")
    static let smartGuideTrendFormat = NSLocalizedString("smartguide.trendFormat", tableName: filename, bundle: .main, value: "%.1f mg/dL per minute", comment: "SmartGuide trend. The number is mg/dL per minute")
    static let smartGuideQualityFormat = NSLocalizedString("smartguide.qualityFormat", tableName: filename, bundle: .main, value: "%.0f %%", comment: "SmartGuide signal quality. The number is a percentage")
    static let smartGuideBackfillFormat = NSLocalizedString("smartguide.backfillFormat", tableName: filename, bundle: .main, value: "Minutes %d to %d of the session, %@", comment: "SmartGuide last history request. Two session minutes, then how long ago")
    static let smartGuideFaultRecordsFormat = NSLocalizedString("smartguide.faultRecordsFormat", tableName: filename, bundle: .main, value: "%d", comment: "SmartGuide count of withheld records")
    static let smartGuideWriteSessionStart = NSLocalizedString("smartguide.writeSessionStart", tableName: filename, bundle: .main, value: "Write the session start time to the sensor", comment: "SmartGuide device screen switch. xDrip+ does this when the sensor's session start differs from its clock by more than two minutes; here it is off until switched on")
    static let smartGuideFlagSessionStopped = NSLocalizedString("smartguide.flagSessionStopped", tableName: filename, bundle: .main, value: "Session stopped", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagBatteryLow = NSLocalizedString("smartguide.flagBatteryLow", tableName: filename, bundle: .main, value: "Battery low", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagWrongSensor = NSLocalizedString("smartguide.flagWrongSensor", tableName: filename, bundle: .main, value: "Wrong sensor type", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagMalfunction = NSLocalizedString("smartguide.flagMalfunction", tableName: filename, bundle: .main, value: "Sensor malfunction", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagAlert = NSLocalizedString("smartguide.flagAlert", tableName: filename, bundle: .main, value: "Sensor alert", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagDeviceFault = NSLocalizedString("smartguide.flagDeviceFault", tableName: filename, bundle: .main, value: "Device fault", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagTimeSync = NSLocalizedString("smartguide.flagTimeSync", tableName: filename, bundle: .main, value: "Time synchronisation needed", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagCalibrationNotAllowed = NSLocalizedString("smartguide.flagCalibrationNotAllowed", tableName: filename, bundle: .main, value: "Calibration not allowed now", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagCalibrationRecommended = NSLocalizedString("smartguide.flagCalibrationRecommended", tableName: filename, bundle: .main, value: "Calibration recommended", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagCalibrationRequired = NSLocalizedString("smartguide.flagCalibrationRequired", tableName: filename, bundle: .main, value: "Calibration required", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagTemperatureHigh = NSLocalizedString("smartguide.flagTemperatureHigh", tableName: filename, bundle: .main, value: "Temperature too high", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagTemperatureLow = NSLocalizedString("smartguide.flagTemperatureLow", tableName: filename, bundle: .main, value: "Temperature too low", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagBelowPatientLow = NSLocalizedString("smartguide.flagBelowPatientLow", tableName: filename, bundle: .main, value: "Below the patient low level", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagAbovePatientHigh = NSLocalizedString("smartguide.flagAbovePatientHigh", tableName: filename, bundle: .main, value: "Above the patient high level", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagBelowHypo = NSLocalizedString("smartguide.flagBelowHypo", tableName: filename, bundle: .main, value: "Below the hypo level", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagAboveHyper = NSLocalizedString("smartguide.flagAboveHyper", tableName: filename, bundle: .main, value: "Above the hyper level", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagFalling = NSLocalizedString("smartguide.flagFalling", tableName: filename, bundle: .main, value: "Falling too fast", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagRising = NSLocalizedString("smartguide.flagRising", tableName: filename, bundle: .main, value: "Rising too fast", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagBelowRange = NSLocalizedString("smartguide.flagBelowRange", tableName: filename, bundle: .main, value: "Below the measuring range", comment: "SmartGuide sensor status flag")
    static let smartGuideFlagAboveRange = NSLocalizedString("smartguide.flagAboveRange", tableName: filename, bundle: .main, value: "Above the measuring range", comment: "SmartGuide sensor status flag")
    static let smartGuideProblemLinkLost = NSLocalizedString("smartguide.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "SmartGuide link problem")
    static let smartGuideProblemNotASmartGuide = NSLocalizedString("smartguide.problemNotASmartGuide", tableName: filename, bundle: .main, value: "The device does not offer the glucose profile", comment: "SmartGuide link problem")
    static let smartGuideProblemPairingNotCompleted = NSLocalizedString("smartguide.problemPairingNotCompleted", tableName: filename, bundle: .main, value: "Pairing was not completed: the PIN is missing or wrong", comment: "SmartGuide link problem")
    static let smartGuideProblemTimedOut = NSLocalizedString("smartguide.problemTimedOut", tableName: filename, bundle: .main, value: "The sensor did not answer in time", comment: "SmartGuide link problem")
    static let smartGuideProblemWriteFailed = NSLocalizedString("smartguide.problemWriteFailed", tableName: filename, bundle: .main, value: "A command could not be written", comment: "SmartGuide link problem")
    static let smartGuideProblemSilent = NSLocalizedString("smartguide.problemSilent", tableName: filename, bundle: .main, value: "The sensor sent nothing for too long, reconnecting", comment: "SmartGuide link problem")
    static let smartGuideProblemInvalidPacket = NSLocalizedString("smartguide.problemInvalidPacket", tableName: filename, bundle: .main, value: "A packet from the sensor could not be read", comment: "SmartGuide link problem")
    static let smartGuideProblemCrcMismatch = NSLocalizedString("smartguide.problemCrcMismatch", tableName: filename, bundle: .main, value: "A record failed its checksum and was dropped", comment: "SmartGuide link problem")
    static let smartGuideProblemSensorFault = NSLocalizedString("smartguide.problemSensorFault", tableName: filename, bundle: .main, value: "The sensor flagged a malfunction: its values are not used", comment: "SmartGuide link problem")
    static let smartGuideProblemStartUnknown = NSLocalizedString("smartguide.problemStartUnknown", tableName: filename, bundle: .main, value: "The session start is not known yet", comment: "SmartGuide link problem")
    static let smartGuideOutcomeQueued = NSLocalizedString("smartguide.outcomeQueued", tableName: filename, bundle: .main, value: "Waiting to be sent", comment: "SmartGuide fingerstick outcome")
    static let smartGuideOutcomeSent = NSLocalizedString("smartguide.outcomeSent", tableName: filename, bundle: .main, value: "Sent, no answer yet", comment: "SmartGuide fingerstick outcome")
    static let smartGuideOutcomeAccepted = NSLocalizedString("smartguide.outcomeAccepted", tableName: filename, bundle: .main, value: "Accepted by the sensor", comment: "SmartGuide fingerstick outcome")
    static let smartGuideOutcomeRefused = NSLocalizedString("smartguide.outcomeRefused", tableName: filename, bundle: .main, value: "Refused by the sensor", comment: "SmartGuide fingerstick outcome")
    static let smartGuideOutcomeNotAllowed = NSLocalizedString("smartguide.outcomeNotAllowed", tableName: filename, bundle: .main, value: "The sensor does not allow a calibration now", comment: "SmartGuide fingerstick outcome")
    static let smartGuideOutcomeExpired = NSLocalizedString("smartguide.outcomeExpired", tableName: filename, bundle: .main, value: "Dropped: too old or before the session start", comment: "SmartGuide fingerstick outcome")

    static func smartGuideProblem(_ problem: SmartGuideLinkProblem) -> String {
        switch problem {
        case .linkLost: return smartGuideProblemLinkLost
        case .notASmartGuide: return smartGuideProblemNotASmartGuide
        case .pairingNotCompleted: return smartGuideProblemPairingNotCompleted
        case .timedOut: return smartGuideProblemTimedOut
        case .writeFailed: return smartGuideProblemWriteFailed
        case .silent: return smartGuideProblemSilent
        case .invalidPacket: return smartGuideProblemInvalidPacket
        case .crcMismatch: return smartGuideProblemCrcMismatch
        case .sensorFault: return smartGuideProblemSensorFault
        case .startUnknown: return smartGuideProblemStartUnknown
        }
    }

    static func smartGuideOutcome(_ outcome: SmartGuideCalibrationOutcome) -> String {
        switch outcome {
        case .queued: return smartGuideOutcomeQueued
        case .sent: return smartGuideOutcomeSent
        case .accepted: return smartGuideOutcomeAccepted
        case .refused: return smartGuideOutcomeRefused
        case .notAllowed: return smartGuideOutcomeNotAllowed
        case .expired: return smartGuideOutcomeExpired
        }
    }

    /// The sensor's status flags as one line, in the order of the three annunciation octets.
    static func smartGuideStatus(_ status: SmartGuideAnnunciation) -> String {
        var names = [String]()
        if status.sessionStopped { names.append(smartGuideFlagSessionStopped) }
        if status.deviceBatteryLow { names.append(smartGuideFlagBatteryLow) }
        if status.sensorTypeIncorrect { names.append(smartGuideFlagWrongSensor) }
        if status.sensorMalfunction { names.append(smartGuideFlagMalfunction) }
        if status.deviceSpecificAlert { names.append(smartGuideFlagAlert) }
        if status.generalDeviceFault { names.append(smartGuideFlagDeviceFault) }
        if status.timeSynchronizationRequired { names.append(smartGuideFlagTimeSync) }
        if status.calibrationNotAllowed { names.append(smartGuideFlagCalibrationNotAllowed) }
        if status.calibrationRecommended { names.append(smartGuideFlagCalibrationRecommended) }
        if status.calibrationRequired { names.append(smartGuideFlagCalibrationRequired) }
        if status.temperatureTooHigh { names.append(smartGuideFlagTemperatureHigh) }
        if status.temperatureTooLow { names.append(smartGuideFlagTemperatureLow) }
        if status.resultLowerThanPatientLow { names.append(smartGuideFlagBelowPatientLow) }
        if status.resultHigherThanPatientHigh { names.append(smartGuideFlagAbovePatientHigh) }
        if status.resultLowerThanHypo { names.append(smartGuideFlagBelowHypo) }
        if status.resultHigherThanHyper { names.append(smartGuideFlagAboveHyper) }
        if status.rateOfDecreaseExceeded { names.append(smartGuideFlagFalling) }
        if status.rateOfIncreaseExceeded { names.append(smartGuideFlagRising) }
        if status.resultLowerThanDeviceCanProcess { names.append(smartGuideFlagBelowRange) }
        if status.resultHigherThanDeviceCanProcess { names.append(smartGuideFlagAboveRange) }
        return names.isEmpty ? smartGuideNoStatus : names.joined(separator: ", ")
    }
}

// MARK: - Sibionics GS3 China

extension Texts_BluetoothPeripheralView {

    static let sibionicsGs3InternationalSubtitle = NSLocalizedString("sibionicsgs3.internationalSubtitle", tableName: filename, bundle: .main, value: "International", comment: "Add device list: subtitle of the international Sibionics GS3")
    static let sibionicsGs3ScanNoticeTitle = NSLocalizedString("sibionicsgs3.scanNoticeTitle", tableName: filename, bundle: .main, value: "Sibionics GS3 China Connection", comment: "Title of the notice shown before scanning for a Sibionics GS3 China sensor")
    static let sibionicsGs3ScanNoticeMessage = NSLocalizedString("sibionicsgs3.scanNoticeMessage", tableName: filename, bundle: .main, value: "For the GS3 sold in China only; the international GS3 is added as Sibionics GS3.\n\nClose the manufacturer's app before connecting. A sensor that was never started is started when xDrip connects to it. Glucose is the value the sensor itself reports.", comment: "Notice shown before scanning for a Sibionics GS3 China sensor")
    static let sibionicsGs3SectionTitle = NSLocalizedString("sibionicsgs3.sectionTitle", tableName: filename, bundle: .main, value: "Sibionics GS3 China", comment: "Heading of the device screen section of a Sibionics GS3 China sensor")
    static let sibionicsGs3BluetoothName = NSLocalizedString("sibionicsgs3.bluetoothName", tableName: filename, bundle: .main, value: "Bluetooth name", comment: "Sibionics GS3 China device screen row")
    static let sibionicsGs3Identity = NSLocalizedString("sibionicsgs3.identity", tableName: filename, bundle: .main, value: "Sensor address", comment: "Sibionics GS3 China device screen row: the address the sensor authenticates with")
    static let sibionicsGs3ProtocolVersion = NSLocalizedString("sibionicsgs3.protocol", tableName: filename, bundle: .main, value: "Protocol", comment: "Sibionics GS3 China device screen row")
    static let sibionicsGs3SensorStart = NSLocalizedString("sibionicsgs3.sensorStart", tableName: filename, bundle: .main, value: "Session start", comment: "Sibionics GS3 China device screen row")
    static let sibionicsGs3RatedEnd = NSLocalizedString("sibionicsgs3.ratedEnd", tableName: filename, bundle: .main, value: "Rated end", comment: "Sibionics GS3 China device screen row")
    static let sibionicsGs3LastReading = NSLocalizedString("sibionicsgs3.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "Sibionics GS3 China device screen row")
    static let sibionicsGs3WaitingForReading = NSLocalizedString("sibionicsgs3.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for a reading", comment: "Sibionics GS3 China device screen")
    static let sibionicsGs3Trend = NSLocalizedString("sibionicsgs3.trend", tableName: filename, bundle: .main, value: "Trend reported by the sensor", comment: "Sibionics GS3 China device screen row")
    static let sibionicsGs3TrendFallingRapidly = NSLocalizedString("sibionicsgs3.trendFallingRapidly", tableName: filename, bundle: .main, value: "Falling quickly", comment: "Sibionics GS3 China trend")
    static let sibionicsGs3TrendFalling = NSLocalizedString("sibionicsgs3.trendFalling", tableName: filename, bundle: .main, value: "Falling", comment: "Sibionics GS3 China trend")
    static let sibionicsGs3TrendStable = NSLocalizedString("sibionicsgs3.trendStable", tableName: filename, bundle: .main, value: "Stable", comment: "Sibionics GS3 China trend")
    static let sibionicsGs3TrendRising = NSLocalizedString("sibionicsgs3.trendRising", tableName: filename, bundle: .main, value: "Rising", comment: "Sibionics GS3 China trend")
    static let sibionicsGs3TrendRisingRapidly = NSLocalizedString("sibionicsgs3.trendRisingRapidly", tableName: filename, bundle: .main, value: "Rising quickly", comment: "Sibionics GS3 China trend")
    static let sibionicsGs3TrendNotDetermined = NSLocalizedString("sibionicsgs3.trendNotDetermined", tableName: filename, bundle: .main, value: "Not determined", comment: "Sibionics GS3 China trend")
    static let sibionicsGs3LastLinkProblem = NSLocalizedString("sibionicsgs3.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "Sibionics GS3 China device screen row")
    static let sibionicsGs3NoLinkProblem = NSLocalizedString("sibionicsgs3.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "Sibionics GS3 China device screen")
    static let sibionicsGs3ProblemLinkLost = NSLocalizedString("sibionicsgs3.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "Sibionics GS3 China link problem")
    static let sibionicsGs3ProblemTimedOut = NSLocalizedString("sibionicsgs3.problemTimedOut", tableName: filename, bundle: .main, value: "The sensor did not answer in time", comment: "Sibionics GS3 China link problem")
    static let sibionicsGs3ProblemNotAGs3 = NSLocalizedString("sibionicsgs3.problemNotAGs3", tableName: filename, bundle: .main, value: "The device does not have the GS3 Bluetooth service", comment: "Sibionics GS3 China link problem")
    static let sibionicsGs3ProblemIdentityUnavailable = NSLocalizedString("sibionicsgs3.problemIdentityUnavailable", tableName: filename, bundle: .main, value: "The sensor address could not be read", comment: "Sibionics GS3 China link problem")
    static let sibionicsGs3ProblemAuthRejected = NSLocalizedString("sibionicsgs3.problemAuthRejected", tableName: filename, bundle: .main, value: "The sensor refused the authentication", comment: "Sibionics GS3 China link problem")
    static let sibionicsGs3ProblemBoundToAnotherAccount = NSLocalizedString("sibionicsgs3.problemBoundToAnotherAccount", tableName: filename, bundle: .main, value: "The sensor is bound to another account", comment: "Sibionics GS3 China link problem")
    static let sibionicsGs3ProblemBindRejected = NSLocalizedString("sibionicsgs3.problemBindRejected", tableName: filename, bundle: .main, value: "The sensor refused to bind", comment: "Sibionics GS3 China link problem")
    static let sibionicsGs3ProblemNoData = NSLocalizedString("sibionicsgs3.problemNoData", tableName: filename, bundle: .main, value: "No data from the sensor for too long", comment: "Sibionics GS3 China link problem")
    static let sibionicsGs3ProblemClockRollback = NSLocalizedString("sibionicsgs3.problemClockRollback", tableName: filename, bundle: .main, value: "The phone clock was set back; waiting until time catches up", comment: "Sibionics GS3 China link problem")

    static func sibionicsGs3TrendName(_ trend: SibionicsGs3Trend) -> String {
        switch trend {
        case .fallingRapidly: return sibionicsGs3TrendFallingRapidly
        case .falling: return sibionicsGs3TrendFalling
        case .stable: return sibionicsGs3TrendStable
        case .rising: return sibionicsGs3TrendRising
        case .risingRapidly: return sibionicsGs3TrendRisingRapidly
        case .notDetermined: return sibionicsGs3TrendNotDetermined
        }
    }

    static func sibionicsGs3Problem(_ problem: SibionicsGs3LinkProblem) -> String {
        switch problem {
        case .linkLost: return sibionicsGs3ProblemLinkLost
        case .timedOut: return sibionicsGs3ProblemTimedOut
        case .notAGs3: return sibionicsGs3ProblemNotAGs3
        case .identityUnavailable: return sibionicsGs3ProblemIdentityUnavailable
        case .authRejected: return sibionicsGs3ProblemAuthRejected
        case .boundToAnotherAccount: return sibionicsGs3ProblemBoundToAnotherAccount
        case .bindRejected: return sibionicsGs3ProblemBindRejected
        case .noData: return sibionicsGs3ProblemNoData
        case .clockRollback: return sibionicsGs3ProblemClockRollback
        }
    }
}

// MARK: - Sibionics GS1 Pro

extension Texts_BluetoothPeripheralView {

    static let sibionicsGs1ProScanNoticeTitle = NSLocalizedString("sibionicsgs1pro.scanNoticeTitle", tableName: filename, bundle: .main, value: "Sibionics GS1 Pro Connection", comment: "Title of the notice shown before scanning for a Sibionics GS1 Pro sensor")
    static let sibionicsGs1ProScanNoticeMessage = NSLocalizedString("sibionicsgs1pro.scanNoticeMessage", tableName: filename, bundle: .main, value: "For the GS1 Pro sold in China. Close the manufacturer's app before connecting.\n\nA sensor that was already started is read at once. A new sensor is started only after you scan its package label on the sensor screen, and that cannot be undone.", comment: "Notice shown before scanning for a Sibionics GS1 Pro sensor")
    static let sibionicsGs1ProSectionTitle = NSLocalizedString("sibionicsgs1pro.sectionTitle", tableName: filename, bundle: .main, value: "Sibionics GS1 Pro", comment: "Heading of the device screen section of a Sibionics GS1 Pro sensor")
    static let sibionicsGs1ProBluetoothName = NSLocalizedString("sibionicsgs1pro.bluetoothName", tableName: filename, bundle: .main, value: "Bluetooth name", comment: "Sibionics GS1 Pro device screen row")
    static let sibionicsGs1ProIdentity = NSLocalizedString("sibionicsgs1pro.identity", tableName: filename, bundle: .main, value: "Sensor address", comment: "Sibionics GS1 Pro device screen row: the address the sensor authenticates with")
    static let sibionicsGs1ProModel = NSLocalizedString("sibionicsgs1pro.model", tableName: filename, bundle: .main, value: "Model", comment: "Sibionics GS1 Pro device screen row")
    static let sibionicsGs1ProLabel = NSLocalizedString("sibionicsgs1pro.label", tableName: filename, bundle: .main, value: "Package label", comment: "Sibionics GS1 Pro device screen row and alert title")
    static let sibionicsGs1ProLabelScannedFormat = NSLocalizedString("sibionicsgs1pro.labelScannedFormat", tableName: filename, bundle: .main, value: "Scanned, code %@", comment: "Sibionics GS1 Pro device screen; %@ is the sensitivity code")
    static let sibionicsGs1ProLabelNotScanned = NSLocalizedString("sibionicsgs1pro.labelNotScanned", tableName: filename, bundle: .main, value: "Not scanned", comment: "Sibionics GS1 Pro device screen")
    static let sibionicsGs1ProLabelRemove = NSLocalizedString("sibionicsgs1pro.labelRemove", tableName: filename, bundle: .main, value: "Remove scanned label", comment: "Sibionics GS1 Pro device screen row")
    static let sibionicsGs1ProLabelScanMessage = NSLocalizedString("sibionicsgs1pro.labelScanMessage", tableName: filename, bundle: .main, value: "xDrip starts a sensor that was never started with the code on this label as soon as it connects. Starting a sensor cannot be undone.", comment: "Message before the camera opens to scan a Sibionics GS1 Pro label")
    static let sibionicsGs1ProLabelMismatchFormat = NSLocalizedString("sibionicsgs1pro.labelMismatchFormat", tableName: filename, bundle: .main, value: "This is not the label of the sensor %@.", comment: "Alert; %@ is the Bluetooth name of the sensor")
    static let sibionicsGs1ProLabelIsOtherSensor = NSLocalizedString("sibionicsgs1pro.labelIsOtherSensor", tableName: filename, bundle: .main, value: "This is not the label of a GS1 Pro sensor", comment: "Label scanner: another Sibionics label was scanned")
    static let sibionicsGs1ProSensorStart = NSLocalizedString("sibionicsgs1pro.sensorStart", tableName: filename, bundle: .main, value: "Session start", comment: "Sibionics GS1 Pro device screen row")
    static let sibionicsGs1ProRatedEnd = NSLocalizedString("sibionicsgs1pro.ratedEnd", tableName: filename, bundle: .main, value: "Rated end", comment: "Sibionics GS1 Pro device screen row")
    static let sibionicsGs1ProLastReading = NSLocalizedString("sibionicsgs1pro.lastReading", tableName: filename, bundle: .main, value: "Last reading", comment: "Sibionics GS1 Pro device screen row")
    static let sibionicsGs1ProWaitingForReading = NSLocalizedString("sibionicsgs1pro.waitingForReading", tableName: filename, bundle: .main, value: "Waiting for a reading", comment: "Sibionics GS1 Pro device screen")
    static let sibionicsGs1ProBattery = NSLocalizedString("sibionicsgs1pro.battery", tableName: filename, bundle: .main, value: "Battery", comment: "Sibionics GS1 Pro device screen row")
    static let sibionicsGs1ProLastLinkProblem = NSLocalizedString("sibionicsgs1pro.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "Sibionics GS1 Pro device screen row")
    static let sibionicsGs1ProNoLinkProblem = NSLocalizedString("sibionicsgs1pro.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "Sibionics GS1 Pro device screen")
    static let sibionicsGs1ProProblemLinkLost = NSLocalizedString("sibionicsgs1pro.problemLinkLost", tableName: filename, bundle: .main, value: "Link lost", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemTimedOut = NSLocalizedString("sibionicsgs1pro.problemTimedOut", tableName: filename, bundle: .main, value: "The sensor did not answer in time", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemNotAGs1Pro = NSLocalizedString("sibionicsgs1pro.problemNotAGs1Pro", tableName: filename, bundle: .main, value: "The device is not a GS1 Pro sensor", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemIdentityUnavailable = NSLocalizedString("sibionicsgs1pro.problemIdentityUnavailable", tableName: filename, bundle: .main, value: "The sensor address could not be read", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemAuthRejected = NSLocalizedString("sibionicsgs1pro.problemAuthRejected", tableName: filename, bundle: .main, value: "The sensor refused the authentication", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemNoClock = NSLocalizedString("sibionicsgs1pro.problemNoClock", tableName: filename, bundle: .main, value: "The sensor did not report its clock", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemActivationRejected = NSLocalizedString("sibionicsgs1pro.problemActivationRejected", tableName: filename, bundle: .main, value: "The sensor refused to start", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemNeedsLabel = NSLocalizedString("sibionicsgs1pro.problemNeedsLabel", tableName: filename, bundle: .main, value: "New sensor: scan its package label to start it", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemLabelMismatch = NSLocalizedString("sibionicsgs1pro.problemLabelMismatch", tableName: filename, bundle: .main, value: "The scanned label belongs to another sensor", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemNoData = NSLocalizedString("sibionicsgs1pro.problemNoData", tableName: filename, bundle: .main, value: "No data from the sensor for too long", comment: "Sibionics GS1 Pro link problem")
    static let sibionicsGs1ProProblemClockRollback = NSLocalizedString("sibionicsgs1pro.problemClockRollback", tableName: filename, bundle: .main, value: "The phone clock was set back; waiting until time catches up", comment: "Sibionics GS1 Pro link problem")

    static func sibionicsGs1ProProblem(_ problem: SibionicsGs1ProLinkProblem) -> String {
        switch problem {
        case .linkLost: return sibionicsGs1ProProblemLinkLost
        case .timedOut: return sibionicsGs1ProProblemTimedOut
        case .notAGs1Pro: return sibionicsGs1ProProblemNotAGs1Pro
        case .identityUnavailable: return sibionicsGs1ProProblemIdentityUnavailable
        case .authRejected: return sibionicsGs1ProProblemAuthRejected
        case .noClock: return sibionicsGs1ProProblemNoClock
        case .activationRejected: return sibionicsGs1ProProblemActivationRejected
        case .needsLabel: return sibionicsGs1ProProblemNeedsLabel
        case .labelMismatch: return sibionicsGs1ProProblemLabelMismatch
        case .noData: return sibionicsGs1ProProblemNoData
        case .clockRollback: return sibionicsGs1ProProblemClockRollback
        }
    }
}

// MARK: - Dexcom G6 preemptive session restart

extension Texts_BluetoothPeripheralView {

    static let dexcomG6RestartSectionTitle = NSLocalizedString("dexcomG6Restart.sectionTitle", tableName: filename, bundle: .main, value: "Session restart", comment: "Dexcom G6 device screen: heading of the preemptive session restart settings")
    static let dexcomG6RestartTitle = NSLocalizedString("dexcomG6Restart.title", tableName: filename, bundle: .main, value: "Restart session ahead of its end", comment: "Dexcom G6 device screen: switch for the preemptive session restart (xDrip+ time travel)")
    static let dexcomG6RestartExtendedTitle = NSLocalizedString("dexcomG6Restart.extendedTitle", tableName: filename, bundle: .main, value: "Extended time travel", comment: "Dexcom G6 device screen: put the restarted session start 3 days back instead of 2 hours, only offered for firmware that xDrip+ tested")
    static let dexcomG6RestartLastTitle = NSLocalizedString("dexcomG6Restart.lastTitle", tableName: filename, bundle: .main, value: "Last restart", comment: "Dexcom G6 device screen: when the latest preemptive session restart was requested")
    static let dexcomG6RestartFooter = NSLocalizedString("dexcomG6Restart.footer", tableName: filename, bundle: .main, value: "Dexcom does not support this: a restart can leave the sensor stopped or give wrong readings, and it does not extend the sensor's own life.", comment: "Dexcom G6 device screen: explanation and warning under the preemptive session restart switch")
    static let dexcomG6RestartFooterCoexistence = NSLocalizedString("dexcomG6Restart.footerCoexistence", tableName: filename, bundle: .main, value: "Not available in co-existence mode: the restart commands must be sent by this app.", comment: "Dexcom G6 device screen: preemptive restart cannot be used in co-existence mode")
    static let dexcomG6RestartFooterFirmwareUnknown = NSLocalizedString("dexcomG6Restart.footerFirmwareUnknown", tableName: filename, bundle: .main, value: "The transmitter firmware has not been read yet. It is read at the next connection. A restart is only sent to firmware that xDrip+ knows to accept it.", comment: "Dexcom G6 device screen: the firmware is not known yet, so the preemptive restart cannot be switched on")
    static let dexcomG6RestartFooterFirmwareNotKnown = NSLocalizedString("dexcomG6Restart.footerFirmwareNotKnown", tableName: filename, bundle: .main, value: "Firmware %@ of this transmitter is not known to accept a restart, so no restart is ever sent.", comment: "Dexcom G6 device screen: the firmware version is not one that accepts a preemptive restart, the argument is the firmware version")
    static let dexcomG6RestartAlertTitle = NSLocalizedString("dexcomG6Restart.alertTitle", tableName: filename, bundle: .main, value: "Restart sessions ahead of their end?", comment: "Dexcom G6 device screen: confirmation title when switching on the preemptive session restart")
    static let dexcomG6RestartAlertMessage = NSLocalizedString("dexcomG6Restart.alertMessage", tableName: filename, bundle: .main, value: "Dexcom does not support a session start in the past. On some firmware the transmitter refuses it and the sensor stops until you start it again. Readings after a restart can be off and may need calibration. The session is restarted once it is older than 9 days. Turn this on only if you accept that.", comment: "Dexcom G6 device screen: confirmation text when switching on the preemptive session restart")
    static let dexcomG6RestartAlertTurnOn = NSLocalizedString("dexcomG6Restart.alertTurnOn", tableName: filename, bundle: .main, value: "Turn on", comment: "Dexcom G6 device screen: confirm button when switching on the preemptive session restart")
    static let dexcomG6RestartNotificationTitle = NSLocalizedString("dexcomG6Restart.notificationTitle", tableName: filename, bundle: .main, value: "Sensor session restart", comment: "Notification title when the Dexcom G6 session is restarted ahead of its end")
    static let dexcomG6RestartNotificationRequested = NSLocalizedString("dexcomG6Restart.notificationRequested", tableName: filename, bundle: .main, value: "The sensor session is being restarted ahead of its end. Check that the next readings are right and calibrate if needed.", comment: "Notification text when the Dexcom G6 session is restarted ahead of its end")
    static let dexcomG6RestartNotificationFailed = NSLocalizedString("dexcomG6Restart.notificationFailed", tableName: filename, bundle: .main, value: "The sensor session could not be restarted. The sensor may have stopped: start it again in xDrip4iOS if readings do not come back.", comment: "Notification text when the preemptive restart of the Dexcom G6 session failed")

}

// MARK: - Libre 2 sensor status and link problem

extension Texts_BluetoothPeripheralView {

    static let libre2LastLinkProblem = NSLocalizedString("libre2.lastLinkProblem", tableName: filename, bundle: .main, value: "Last link problem", comment: "Libre 2 device screen row: why the link to the sensor stopped")
    static let libre2NoLinkProblem = NSLocalizedString("libre2.noLinkProblem", tableName: filename, bundle: .main, value: "None since the last reading", comment: "Libre 2 device screen row: no link problem since the last valid reading")
    static let libre2LinkProblemNoFrames = NSLocalizedString("libre2.linkProblem.noFrames", tableName: filename, bundle: .main, value: "Connected, but no data from the sensor", comment: "Libre 2 device screen: the link was up but the sensor sent no complete data for 2.5 minutes")
    static let libre2LinkProblemLost = NSLocalizedString("libre2.linkProblem.lost", tableName: filename, bundle: .main, value: "Link lost before any data: %@", comment: "Libre 2 device screen: the link ended without data, the argument is the system's description of why")

    static let libre2StatusUnknown = NSLocalizedString("libre2.status.unknown", tableName: filename, bundle: .main, value: "No data yet", comment: "Libre 2 sensor status: nothing received yet")
    static let libre2StatusOk = NSLocalizedString("libre2.status.ok", tableName: filename, bundle: .main, value: "Sensor OK", comment: "Libre 2 sensor status: readings arrive")
    static let libre2StatusWarmingUp = NSLocalizedString("libre2.status.warmingUp", tableName: filename, bundle: .main, value: "Sensor warming up", comment: "Libre 2 sensor status: first hour of the sensor")
    static let libre2StatusSensorError = NSLocalizedString("libre2.status.sensorError", tableName: filename, bundle: .main, value: "Sensor error", comment: "Libre 2 sensor status: the sensor sends data without a glucose value")
    static let libre2StatusReplaceSensor = NSLocalizedString("libre2.status.replaceSensor", tableName: filename, bundle: .main, value: "Replace sensor?", comment: "Libre 2 sensor status: the sensor error lasted 10 minutes")
    static let libre2StatusScanSensor = NSLocalizedString("libre2.status.scanSensor", tableName: filename, bundle: .main, value: "Scan the sensor again", comment: "Libre 2 sensor status: data from the sensor can no longer be decoded")
    static let libre2StatusNoSignal = NSLocalizedString("libre2.status.noSignal", tableName: filename, bundle: .main, value: "No signal", comment: "Libre 2 sensor status: no data for 10 minutes")
    static let libre2StatusEnded = NSLocalizedString("libre2.status.ended", tableName: filename, bundle: .main, value: "Sensor ended", comment: "Libre 2 sensor status: the sensor reached its wear time")

    static let libre2InfoSensorError = NSLocalizedString("libre2.info.sensorError", tableName: filename, bundle: .main, value: "The sensor sends data, but for several minutes without a glucose value. This often passes by itself. Keep the phone near the sensor and wait. If it lasts, the sensor may be faulty.", comment: "Libre 2 sensor status explanation")
    static let libre2InfoReplaceSensor = NSLocalizedString("libre2.info.replaceSensor", tableName: filename, bundle: .main, value: "The sensor has sent no glucose value for more than 10 minutes. It is probably faulty or not inserted well. If it does not recover, replace it. A valid reading clears this message.", comment: "Libre 2 sensor status explanation")
    static let libre2InfoScanSensor = NSLocalizedString("libre2.info.scanSensor", tableName: filename, bundle: .main, value: "The data from the sensor can no longer be decoded with the key this app holds, for example after another app scanned the sensor. Scan the sensor with the phone again.", comment: "Libre 2 sensor status explanation")
    static let libre2InfoNoSignal = NSLocalizedString("libre2.info.noSignal", tableName: filename, bundle: .main, value: "No data has arrived from the sensor for 10 minutes. The connection status above says what the app is doing. It keeps trying to connect, also in the background.", comment: "Libre 2 sensor status explanation")
    static let libre2InfoEnded = NSLocalizedString("libre2.info.ended", tableName: filename, bundle: .main, value: "The sensor has reached the end of its wear time. Start a new sensor.", comment: "Libre 2 sensor status explanation")

    static func libre2StatusTitle(_ status: Libre2SensorStatus) -> String {
        switch status {
        case .unknown: return libre2StatusUnknown
        case .ok: return libre2StatusOk
        case .warmingUp: return libre2StatusWarmingUp
        case .sensorError: return libre2StatusSensorError
        case .replaceSensor: return libre2StatusReplaceSensor
        case .scanSensor: return libre2StatusScanSensor
        case .noSignal: return libre2StatusNoSignal
        case .ended: return libre2StatusEnded
        }
    }

    /// What a status means and what to do about it, nil for the statuses that need no explanation.
    static func libre2StatusExplanation(_ status: Libre2SensorStatus) -> String? {
        switch status {
        case .sensorError: return libre2InfoSensorError
        case .replaceSensor: return libre2InfoReplaceSensor
        case .scanSensor: return libre2InfoScanSensor
        case .noSignal: return libre2InfoNoSignal
        case .ended: return libre2InfoEnded
        case .unknown, .ok, .warmingUp: return nil
        }
    }

    static func libre2LinkProblemText(_ problem: Libre2DeviceStatus.LinkProblem) -> String {
        switch problem {
        case .noFrames: return libre2LinkProblemNoFrames
        case let .lost(error): return String(format: libre2LinkProblemLost, error)
        }
    }

}
