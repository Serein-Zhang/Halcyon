import AppKit
import HalcyonCore
import HalcyonPlatform

extension AppDelegate {
    // MARK: Sampling

    /// Samples off the main actor; a restart takes a fresh sample immediately. Each sample reads
    /// what enabled modules, menu-bar items and alerts need, plus what curves and rules read while
    /// Fan Control is on.
    func restartSampling() {
        model.observeFanControl(state)
        samples?.cancel()
        samples = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let fanControl = model.isEnabled(.fanControl)
                let groups = SamplingPlan.groups(
                    modules: model.enabledModules, settings: settings, statusItems: statusItems,
                    fanControl: automationRules.samplingGroups(curves: state.curves)
                        .union(state.curveSamplingGroups))
                let includingRawSMC = model.wantsRawSensors
                model.beginSample(includingRawSMC: includingRawSMC)
                let snapshot = await sampler.read(
                    groups: groups, includeSMCSensors: includingRawSMC,
                    smcSensorKeys: settings.referencedSMCKeys(
                        includingFavorites: model.isEnabled(.sensors)
                    )
                    .union(statusItems.referencedSMCKeys)
                    .union(
                        fanControl
                            ? state.curveSMCKeys.union(automationRules.referencedSMCKeys) : []),
                    primaryTemperatureSource: settings.primaryTemperatureSource,
                    includeSystemDetails: model.mainWindowVisible,
                    networkSelection: NetworkInterfaceSelection.stored())
                guard !Task.isCancelled else { return }
                state.snapshot = snapshot
                model.record(snapshot, includedRawSMC: includingRawSMC)
                alerts.evaluate(snapshot.temperature, settings: settings)
                alerts.evaluateSensorsAndFans(snapshot, settings: settings)
                if model.isEnabled(.fanControl) {
                    // Trial expiry can occur while a fixed or curve mode is already active. Check
                    // before curve re-targeting; licensed and monitoring-only sessions do not repeat
                    // Keychain reads.
                    if case .trial = access.state, state.status.isHalcyonControlling {
                        access.refresh()
                    }
                    await enforceAccess()
                    await state.refresh(presets: draft.presets)
                    // Only the first call resumes; it waits until the fan ranges are known.
                    if !snapshot.fanList.isEmpty {
                        await state.resumeAtLaunch(presets: draft.presets)
                    }
                    await enforceAccess()
                    await automationRules.evaluate(
                        snapshot: snapshot, state: state, presets: draft.presets)
                } else {
                    // Halcyon holds no fans while Fan Control is off. An unconfirmed hand-back keeps
                    // following the helper's state and is retried on the next sample.
                    if state.status.isHalcyonControlling {
                        await state.refresh(presets: draft.presets)
                    }
                    _ = await state.prepareForModuleOff(presets: draft.presets)
                }
                widgetBridge.publish(
                    snapshot: snapshot, status: state.status,
                    presets: draft.presets, curves: state.curves,
                    statusWord: model.statusAssessment?.word)
                updateStatusItem()
                if model.longHistoryEnabled { await model.archiveLatestTelemetry() }
                let interval = settings.samplingInterval.seconds
                let idle = !model.mainWindowVisible && !model.popoverVisible
                    && !state.status.isHalcyonControlling
                try? await Task.sleep(for: .seconds(interval),
                                      tolerance: idle ? .seconds(interval / 20) : nil)
            }
        }
    }

    func settingsDidChange() {
        let networkSelectionChanged = networkSelectionPreferenceDidChange()
        let updated = AppSettings(defaults: .standard)
        let updatedItems = StatusItemsConfiguration.load()
        guard updated != settings || updatedItems != statusItems else {
            if networkSelectionChanged { restartSampling() }
            return
        }
        let previous = settings
        let previousItems = statusItems
        settings = updated
        statusItems = updatedItems
        let modulesChanged = updated.enabledModules != previous.enabledModules
        if modulesChanged {
            model.applyModules(updated.enabledModules)
            updateViewMenu()
        }
        if updated.historyLength != previous.historyLength
            || updated.samplingInterval != previous.samplingInterval
            || updated.longHistoryEnabled != previous.longHistoryEnabled
        {
            model.configureHistory(updated)
        }
        if modulesChanged
            || networkSelectionChanged
            || updated.samplingInterval != previous.samplingInterval
            || updated.primaryTemperatureSource != previous.primaryTemperatureSource
            || updated.referencedSMCKeys(includingFavorites: true)
                != previous.referencedSMCKeys(includingFavorites: true)
            || updatedItems.referencedSMCKeys != previousItems.referencedSMCKeys
        {
            restartSampling()
        }
        updateStatusItem()
    }

    func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let presentation = StatusItemsText.make(
            state.snapshot, configuration: statusItems, unit: settings.temperatureUnit,
            previous: renderedStatusPresentation)
        let controlling = state.status.isHalcyonControlling
        if statusItemShowsControl != controlling {
            statusItemShowsControl = controlling
            button.toolTip =
                controlling
                ? String(localized: "清晏 · Halcyon — 正在控制风扇")
                : String(localized: "清晏 · Halcyon")
        }
        guard renderedStatusPresentation != presentation else { return }
        if renderedStatusPresentation?.hasSameImageContent(as: presentation) != true {
            button.image = StatusItemsRenderer.image(presentation, brandImage: Self.statusImage)
            button.imagePosition = .imageOnly
            button.title = ""
        }
        renderedStatusPresentation = presentation
        let spoken = presentation.accessibilityText
        if renderedStatusAccessibilityText != spoken {
            renderedStatusAccessibilityText = spoken
            button.setAccessibilityLabel(
                spoken.isEmpty
                    ? String(localized: "清晏 · Halcyon")
                    : String(localized: "清晏 · Halcyon, \(spoken)"))
        }
    }
}
