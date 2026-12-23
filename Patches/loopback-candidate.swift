    /// Keeps offering 10.7.0.1 until Bonjour or this route authenticates.
    private func offerLoopbackCandidates(token: UUID) async {
        var delay = Duration.seconds(2)
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            delay = .seconds(1)
            guard var state = browsingState, state.token == token else {
                return
            }
            guard activeCandidateServiceKey == nil else {
                continue
            }
            let reachable = Set(state.matchesByServiceName.values)
                .union(claimedDeviceIDs)
            for device in state.knownDevices
                where !reachable.contains(device.deviceID)
            {
                let key = "loopback-\(device.deviceID.rawValue)"
                guard !state.queuedVerificationServiceNames.contains(key),
                      let service = try? Self.loopbackService(for: device)
                else {
                    continue
                }
                state.rejectedServiceNames.remove(key)
                state.nextCandidateRevision &+= 1
                state.revisionsByServiceName[key] = state.nextCandidateRevision
                state.servicesByName[key] = service
                enqueueCandidateVerification(key, state: &state)
            }
            browsingState = state
            startCandidateVerificationIfNeeded(token: token)
        }
    }

    private static func loopbackService(
        for device: KnownRemotePairingDevice
    ) throws -> ValidatedRemotePairingService {
        let identifier = UUID().uuidString
        let endpoint = try NativeResolvedEndpoint(
            family: .ipv4,
            address: Data([10, 7, 0, 1]),
            scopeID: 0,
            port: 49152
        )
        return try ValidatedRemotePairingService(
            serviceName: identifier,
            hostName: "loopback.local.",
            port: 49152,
            resolvedEndpoints: [endpoint],
            txtRecord: RemotePairingTXTCodec.encode([
                RemotePairingTXTEntry(key: .identifier, value: identifier),
                RemotePairingTXTEntry(
                    key: .authTag,
                    value: device.authTag(for: identifier)
                        .base64EncodedString()
                ),
                RemotePairingTXTEntry(key: .flags, value: "0"),
                RemotePairingTXTEntry(key: .version, value: "26"),
                RemotePairingTXTEntry(key: .minimumVersion, value: "8")
            ])
        )
    }
