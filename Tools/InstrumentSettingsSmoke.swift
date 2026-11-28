import Foundation

/// 验证分辨率保存、扫码保留，以及实际 CarPlay 显示配置。
enum InstrumentSettingsSmoke {
    static func run() throws {
        let defaults = UserDefaults.standard
        let keys = ["wifiSSID", "easyConnHost", "speakerAudio", "keepLocalConnectionInBackground", "liveActivityBLEKeepAlive", "silentAudioKeepAlive", "instrumentButtonBindings", "rightHandDrive", "carPlayResolution", "negotiatedVideoWidth", "negotiatedVideoHeight", "forwardHeadUnitTouch", "carPlayAuthMode", "remoteMFiServerURL", "autoConnectInstrument", "autoStartCarPlay", "autoStopCarPlayOnDisconnect", "wifiChannel", "squareCarPlay", "discoverInstrument", "instrumentName", "weatherCacheMinutes", "carPlayPort", "mediaButtonTest"]
        let previous = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in previous {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set(true, forKey: "mediaButtonTest")
        defaults.set(Data([1,2,3]), forKey: "instrumentButtonBindings")
        _ = InstrumentSettings.preferences()
        precondition(defaults.object(forKey: "mediaButtonTest") == nil)
        precondition(defaults.object(forKey: "instrumentButtonBindings") == nil)
        print("PASS: obsolete media experiment and button bindings are cleared without restoring input handlers")
        defaults.removeObject(forKey: "carPlayPort")
        precondition(InstrumentSettings.preferences().carPlayPort == 7000)
        precondition(InstrumentSettings.empty.carPlayPort == 7000)
        for invalid in [-1, 0, 65536, 999999] {
            defaults.set(invalid, forKey: "carPlayPort")
            precondition(InstrumentSettings.preferences().carPlayPort == 7000)
        }
        for port in [UInt16(1), 7000, 7002, 65535] {
            var value = InstrumentSettings.empty; value.carPlayPort = port
            _ = try value.save()
            precondition(InstrumentSettings.preferences().carPlayPort == port)
        }
        var invalidPort = InstrumentSettings.empty; invalidPort.carPlayPort = 0
        precondition((try? invalidPort.validated(requireInstrument: false)) == nil)
        print("PASS: CarPlay control port default, range validation and persistence including 7002")
        defaults.removeObject(forKey: "weatherCacheMinutes")
        precondition(InstrumentSettings.preferences().weatherCacheMinutes == 30)
        precondition(InstrumentSettings.empty.weatherCacheMinutes == 30)
        for invalid in [-1, 0, 15, 999] {
            defaults.set(invalid, forKey: "weatherCacheMinutes")
            precondition(InstrumentSettings.preferences().weatherCacheMinutes == 30)
        }
        for minutes in InstrumentSettings.weatherCacheOptions {
            var value = InstrumentSettings.empty; value.weatherCacheMinutes = minutes
            _ = try value.save()
            precondition(InstrumentSettings.preferences().weatherCacheMinutes == minutes)
        }
        var invalidWeather = InstrumentSettings.empty; invalidWeather.weatherCacheMinutes = 0
        precondition((try? invalidWeather.validated(requireInstrument: false)) == nil)
        print("PASS: configurable weather cache defaults to 30 minutes, persists valid options and rejects invalid values")
        defaults.removeObject(forKey: "carPlayResolution")
        defaults.removeObject(forKey: "negotiatedVideoWidth")
        defaults.removeObject(forKey: "negotiatedVideoHeight")
        defaults.removeObject(forKey: "forwardHeadUnitTouch")
        defaults.removeObject(forKey: "liveActivityBLEKeepAlive")
        defaults.removeObject(forKey: "silentAudioKeepAlive")
        defaults.removeObject(forKey: "autoConnectInstrument")
        defaults.removeObject(forKey: "autoStartCarPlay")
        defaults.removeObject(forKey: "autoStopCarPlayOnDisconnect")
        precondition(!InstrumentSettings.preferences().autoStopCarPlayOnDisconnect && !InstrumentSettings.empty.autoStopCarPlayOnDisconnect)
        precondition(InstrumentSettings.preferences().forwardHeadUnitTouch && InstrumentSettings.empty.forwardHeadUnitTouch)
        defaults.removeObject(forKey: "squareCarPlay")
        precondition(!InstrumentSettings.preferences().squareCarPlay)
        precondition(!InstrumentSettings.preferences().autoConnectInstrument && !InstrumentSettings.preferences().autoStartCarPlay)
        defaults.set(true, forKey: "speakerAudio") // 旧版声音偏好不再开启虚拟 CarPlay 音频。
        precondition(!InstrumentSettings.preferences().liveActivityKeepAlive && InstrumentSettings.preferences().silentAudioKeepAlive)
        precondition(InstrumentSettings.empty.silentAudioKeepAlive)
        defaults.set(false, forKey: "silentAudioKeepAlive")
        precondition(!InstrumentSettings.preferences().silentAudioKeepAlive, "explicit opt-out must survive reload")
        defaults.set(true, forKey: "silentAudioKeepAlive")
        precondition(InstrumentSettings.preferences().silentAudioKeepAlive)
        precondition(InstrumentSettings.preferences().resolution == .autoMatch)
        precondition(InstrumentSettings.preferences().resolvedDimensions.width == 2016 && InstrumentSettings.preferences().resolvedDimensions.height == 756)
        InstrumentSettings.saveNegotiatedDimensions(width: 1920, height: 720)
        precondition(InstrumentSettings.preferences().resolvedDimensions.width == 1920 && InstrumentSettings.preferences().resolvedDimensions.height == 720)
        defaults.set("1280x720", forKey: "carPlayResolution")
        precondition(InstrumentSettings.preferences().resolution == .hd)
        precondition(InstrumentSettings.preferences().resolvedDimensions.width == 1280 && InstrumentSettings.preferences().resolvedDimensions.height == 720)
        defaults.set("invalid", forKey: "carPlayResolution")
        precondition(InstrumentSettings.preferences().resolution == .autoMatch)
        defaults.removeObject(forKey: "negotiatedVideoWidth")
        defaults.removeObject(forKey: "negotiatedVideoHeight")
        let invitation = try EasyConnInvitation(payload: "http://192.168.70.72/connect?action=wifi&ssid=Test&pwd=&ip=192.168.70.72")
        let carQR = try EasyConnInvitation(payload: "http://www.carbit.com.cn/downsdk/767/768/_sdk?modelid=66660798&action=9&ssid=DIRECT-go-Test&pwd=12345678&name=HJ-Sync-Test")
        var previousNetwork = InstrumentSettings.empty.applying(invitation)
        previousNetwork.autoConnectInstrument = true; previousNetwork.autoStartCarPlay = true
        previousNetwork.carPlayPort = 7002
        let discoveredNetwork = try previousNetwork.applying(carQR).validated(requireInstrument: true)
        precondition(discoveredNetwork.host.isEmpty && discoveredNetwork.discoverInstrument && discoveredNetwork.canConnect)
        precondition(discoveredNetwork.carPlayPort == 7002, "QR changes must preserve the CarPlay control port")
        precondition(discoveredNetwork.autoConnectInstrument && discoveredNetwork.autoStartCarPlay)
        // 偏好保存测试不写真实网络密码到测试机器钥匙串。
        var preferenceOnly = discoveredNetwork; preferenceOnly.ssid = ""; preferenceOnly.password = ""
        _ = try preferenceOnly.save()
        precondition(InstrumentSettings.preferences().host.isEmpty && InstrumentSettings.preferences().discoverInstrument)
        precondition(InstrumentSettings.preferences().instrumentName == "HJ-Sync-Test")
        precondition(!discoveredNetwork.applying(invitation).discoverInstrument, "explicit QR IP must bypass discovery")
        print("PASS: no-IP QR clears stale IP, persists discovery and preserves auto-connect settings")
        defaults.removeObject(forKey: "wifiChannel")
        precondition(InstrumentSettings.preferences().wifiChannel == 36)
        for invalid in [-1, 0, 197, 999] {
            defaults.set(invalid, forKey: "wifiChannel")
            precondition(InstrumentSettings.preferences().wifiChannel == 36)
        }
        for channel in [UInt8(1), 6, 36, 149, 196] {
            var value = InstrumentSettings.empty
            value.wifiChannel = channel; _ = try value.save()
            precondition(InstrumentSettings.preferences().wifiChannel == channel)
            precondition(value.applying(invitation).wifiChannel == channel)
        }
        var invalidChannel = InstrumentSettings.empty; invalidChannel.wifiChannel = 0
        precondition((try? invalidChannel.validated(requireInstrument: false)) == nil)
        print("PASS: Wi-Fi channel defaults, validation, persistence and QR preservation")
        // 同一网络配置供 CarPlay 和仪表校验，扫码整体覆盖网络值且保留其它偏好。
        var shared = InstrumentSettings.empty
        shared.ssid = "Home-Test"; shared.password = "home-test-pass"; shared.wifiChannel = 149; shared.carPlayPort = 7002
        let network = try shared.sharedWiFiConfiguration()
        precondition(network.ssid == shared.ssid && network.password == shared.password && network.channel == shared.wifiChannel)
        let start = try AccessoryMessages.startSession(address: "192.168.75.26", port: shared.carPlayPort, deviceID: "02:00:00:00:00:01", wifi: network)
        let wireless = try IAP2Parameter.parse(start.parameters.first { $0.id == 1 }!.value)
        precondition(wireless.first { $0.id == 0 }?.value == Data("Home-Test\0".utf8))
        precondition(wireless.first { $0.id == 1 }?.value == Data("home-test-pass\0".utf8))
        precondition(wireless.first { $0.id == 2 }?.value == Data([149]))
        let qrBase = "http://192.168.70.72/connect?action=wifi&ssid=Cluster-Test&pwd=cluster-pass&ip=192.168.70.72"
        for (parameter, channel) in [("channel=6", UInt8(6)), ("wifiChannel=36", UInt8(36))] {
            let scanned = try shared.applying(EasyConnInvitation(payload: qrBase + "&" + parameter)).validated(requireInstrument: true)
            let sharedNetwork = try scanned.sharedWiFiConfiguration()
            precondition(scanned.ssid == "Cluster-Test" && scanned.password == "cluster-pass" && scanned.wifiChannel == channel)
            precondition(sharedNetwork.ssid == scanned.ssid && sharedNetwork.password == scanned.password && sharedNetwork.channel == channel)
            precondition(scanned.carPlayPort == 7002)
        }
        let withoutChannel = try shared.applying(EasyConnInvitation(payload: qrBase))
        precondition(withoutChannel.wifiChannel == 149)
        for invalid in ["channel=0", "channel=197", "channel=", "channel=1.5", "channel=6&wifiChannel=36"] {
            precondition((try? EasyConnInvitation(payload: qrBase + "&" + invalid)) == nil)
        }
        print("PASS: shared Wi-Fi feeds CarPlay session fields; QR overwrites network and optional channel without resetting CarPlay port")

        for square in [false, true] {
            var value = InstrumentSettings.empty; value.squareCarPlay = square; _ = try value.save()
            precondition(InstrumentSettings.preferences().squareCarPlay == square)
            precondition(value.applying(invitation).squareCarPlay == square)
            var config = ReceiverConfiguration(address: "127.0.0.1", ssid: "", password: "", deviceID: "02:00:00:00:00:01")
            config.squareCarPlay = square
            let info = CarPlayInfo.build(config)
            precondition((info["hidDevices"] as? [[String: Any]])?.count == 1)
            let display = (info["displays"] as! [[String: Any]])[0]
            let area = (display["viewAreas"] as! [[String: Any]])[0]
            precondition((display["cornerMasks"] as? Bool == true) == square)
            precondition((area["safeArea"] == nil) == square, "corner masks and safeArea must never be declared together")
            _ = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        }
        print("PASS: square CarPlay defaults, persistence, QR preservation and mutually exclusive corner-mask/safe-area declarations")
        precondition(!InstrumentSettings.empty.canConnect)
        var complete = InstrumentSettings.empty.applying(invitation)
        precondition(complete.canConnect, "configured open Wi-Fi and IPv4 must permit connection")
        complete.passwordIsKnown = false
        precondition(!complete.canConnect, "unknown credentials must not auto-connect")
        complete.passwordIsKnown = true; complete.host = ""
        precondition(!complete.canConnect, "missing IPv4 must not auto-connect")
        complete.host = "invalid"
        precondition(!complete.canConnect, "invalid IPv4 must not auto-connect")
        complete.host = invitation.host; complete.ssid = ""
        precondition(!complete.canConnect, "missing Wi-Fi name must not auto-connect")
        for connect in [false, true] {
            for start in [false, true] {
                var value = InstrumentSettings.empty
                value.autoConnectInstrument = connect; value.autoStartCarPlay = start
                _ = try value.save()
                let restored = InstrumentSettings.preferences()
                precondition(restored.autoConnectInstrument == connect && restored.autoStartCarPlay == start)
                let scanned = restored.applying(invitation)
                precondition(scanned.autoConnectInstrument == connect && scanned.autoStartCarPlay == start)
            }
        }
        for stop in [false, true] {
            var value = InstrumentSettings.empty
            value.autoStopCarPlayOnDisconnect = stop
            _ = try value.save()
            let restored = InstrumentSettings.preferences()
            precondition(restored.autoStopCarPlayOnDisconnect == stop)
            precondition(restored.applying(invitation).autoStopCarPlayOnDisconnect == stop)
            precondition(restored.applying(carQR).autoStopCarPlayOnDisconnect == stop)
        }
        print("PASS: auto-connect defaults/persistence/QR preservation and complete network configuration requirements")
        print("PASS: auto-stop on instrument disconnect defaults off, persists both states and survives IP/no-IP QR updates")
        for live in [false, true] {
            for silent in [false, true] {
                var settings = InstrumentSettings.empty
                settings.liveActivityKeepAlive = live; settings.silentAudioKeepAlive = silent
                _ = try settings.save()
                let restored = InstrumentSettings.preferences()
                precondition(restored.liveActivityKeepAlive == live && restored.silentAudioKeepAlive == silent)
                precondition(restored.allowsBackgroundConnection == (live || silent))
                let scanned = restored.applying(invitation)
                precondition(scanned.liveActivityKeepAlive == live && scanned.silentAudioKeepAlive == silent)
            }
        }
        let iconsURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/CarPlayIcons")
        precondition(InstrumentSettings.Resolution(rawValue: "800x384") == .haojueInstrument)
        precondition(InstrumentSettings.Resolution.haojueInstrument.dimensions.width == 800)
        precondition(InstrumentSettings.Resolution.haojueInstrument.dimensions.height == 384)
        precondition(InstrumentSettings.Resolution(rawValue: "2016x756") == .mondeoHalf)
        precondition(InstrumentSettings.Resolution.mondeoHalf.dimensions.width == 2016 && InstrumentSettings.Resolution.mondeoHalf.dimensions.height == 756)
        for forwardTouch in [false, true] {
            var value = InstrumentSettings.empty
            value.forwardHeadUnitTouch = forwardTouch
            _ = try value.save()
            precondition(InstrumentSettings.preferences().forwardHeadUnitTouch == forwardTouch)
            precondition(value.applying(invitation).forwardHeadUnitTouch == forwardTouch)
        }
        defaults.removeObject(forKey: "carPlayAuthMode")
        defaults.removeObject(forKey: "remoteMFiServerURL")
        precondition(InstrumentSettings.preferences().authMode == .localFiles)
        var remoteInvalid = InstrumentSettings.empty
        remoteInvalid.authMode = .remoteMFi
        remoteInvalid.remoteMFiURL = ""
        precondition((try? remoteInvalid.validated(requireInstrument: false)) == nil)
        remoteInvalid.remoteMFiURL = "ftp://192.168.1.10:8000"
        precondition((try? remoteInvalid.validated(requireInstrument: false)) == nil)
        var remoteValid = InstrumentSettings.empty
        remoteValid.authMode = .remoteMFi
        remoteValid.remoteMFiURL = "http://192.168.1.10:8000/"
        let savedRemote = try remoteValid.save()
        precondition(savedRemote.remoteMFiURL == "http://192.168.1.10:8000")
        precondition(InstrumentSettings.preferences().authMode == .remoteMFi)
        precondition(InstrumentSettings.preferences().remoteMFiURL == "http://192.168.1.10:8000")
        precondition(savedRemote.applying(invitation).authMode == .remoteMFi)
        precondition(savedRemote.applying(invitation).remoteMFiURL == "http://192.168.1.10:8000")
        var localReset = InstrumentSettings.empty
        localReset.authMode = .localFiles
        localReset.remoteMFiURL = ""
        _ = try localReset.save()
        precondition(InstrumentSettings.preferences().authMode == .localFiles)
        print("PASS: Remote MFI auth mode validation, normalization, persistence and QR preservation")
        for resolution in InstrumentSettings.Resolution.allCases {
            var settings = InstrumentSettings.empty
            settings.resolution = resolution
            _ = try settings.save()
            precondition(InstrumentSettings.preferences().resolution == resolution)
            precondition(settings.applying(invitation).resolution == resolution)
            var config = ReceiverConfiguration(address: "127.0.0.1", ssid: "", password: "", deviceID: "02:00:00:00:00:01")
            config.width = settings.resolution.dimensions.width
            config.height = settings.resolution.dimensions.height
            precondition(config.name == "MotoCar")
            precondition(!config.audioEnabled)
            let info = CarPlayInfo.build(config, iconDirectory: iconsURL)
            precondition(info["audioFormats"] == nil && info["audioLatencies"] == nil)
            let resources = (info["modes"] as! [String: Any])["resources"] as! [[String: Any]]
            precondition(resources.count == 1 && resources[0]["resourceID"] as? Int == 1)
            precondition((info["features"] as! NSNumber).uint64Value == CarPlayInfo.features(audio: false))
            precondition(info["name"] as? String == "MotoCar")
            precondition(info["oemIconLabel"] as? String == "ford carplay" && info["oemIconVisible"] as? Bool == true)
            let icons = info["oemIcons"] as! [[String: Any]]
            precondition(icons.count == 3)
            for icon in icons {
                let png = icon["imageData"] as! Data
                precondition(png.starts(with: [137,80,78,71,13,10,26,10]) && icon["prerendered"] as? Bool == true)
            }
            _ = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            let devices = info["hidDevices"] as! [[String: Any]]
            precondition(devices.count == 1 && devices[0]["uuid"] as? String == "2a2a2a2a")
            let display = (info["displays"] as! [[String: Any]])[0]
            precondition(display["features"] as? Int == 10)
            precondition(display["widthPixels"] as? Int == config.width)
            precondition(display["heightPixels"] as? Int == config.height)
            if resolution == .haojueInstrument {
                precondition(display["widthPhysical"] as? Int == 180)
            } else if resolution == .mondeoHalf {
                precondition((display["widthPhysical"] as? Int ?? 0) >= 300)
            }
            let area = (display["viewAreas"] as! [[String: Any]])[0]
            precondition(area["widthPixels"] as? Int == config.width && area["heightPixels"] as? Int == config.height)
        }
        print("PASS: keep-alive defaults/persistence/QR preservation, video-only audio capability and all resolution presets")
    }
}
