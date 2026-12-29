#!/usr/bin/env ruby
# frozen_string_literal: true

# Source-level baseline only: no Swift execution, network, Xcode or UI automation.
# Checks are scoped to production methods, not duplicated Ruby business logic.
# This is not a Swift parser; equivalent refactors may require predicate updates.
root = File.expand_path('..', __dir__)
directory = File.join(root, 'BilibiliLive/Module/ViewController')
browser = File.read(File.join(directory, 'FeedFlowBrowserViewController.swift'))
featured = File.read(File.join(directory, 'FeaturedBrowserViewController.swift'))
screen = File.read(File.join(directory, 'FeedFlowScreen.swift'))
state = File.read(File.join(directory, 'FeedFlowDisplayState.swift'))

def method_source(source, name)
  # Current Swift methods close at four-space indentation; fail closed if absent.
  body = source[/^    [^\n]*\bfunc #{Regexp.escape(name)}\(.*?^    \}/m]
  abort "FAIL: cannot locate production method #{name}" unless body
  body.lines.reject { |line| line.lstrip.start_with?('//') }.join
end

def ordered?(source, *fragments)
  text = source.gsub(/\s+/, ' ')
  cursor = 0
  fragments.all? do |fragment|
    position = text.index(fragment.gsub(/\s+/, ' '), cursor)
    cursor = position + fragment.gsub(/\s+/, ' ').length if position
    !position.nil?
  end
end

counts = Hash.new(0)
failures = []
check = lambda do |group, label, condition|
  counts[group] += 1
  if condition
    puts "PASS [#{group}]: #{label}"
  else
    failures << "[#{group}]: #{label}"
    warn "FAIL [#{group}]: #{label}"
  end
end

convert = method_source(featured, 'toFeaturedFeedFlowItem')
check.call('pagination', 'only playable av items with positive aid/cid/duration pass',
           ordered?(convert, 'guard goto == "av", can_play == 1 else { return nil }',
                    'guard aidValue > 0, cidValue > 0, durationValue > 0 else { return nil }',
                    'durationValue > maxDuration', 'return nil', 'return FeedFlowItem('))
reset = method_source(featured, 'reset')
check.call('pagination', 'reset snapshots duration setting and clears cursor/dedup/end state',
           ordered?(reset, 'durationLimit = Settings.featuredDurationLimit',
                    'lastSourceIdx = nil', 'seenItemKeys = []', 'hasMore = true'))

%w[refreshFromStart loadMoreItems].each do |name|
  body = method_source(featured, name)
  check.call('pagination', "#{name}: bounded source-page scan and identity dedup",
             body.match?(/while \w+\.count < targetCount, pagesScanned < maxSourcePages/) &&
             ordered?(body, 'pagesScanned += 1',
                      '.compactMap { $0.toFeaturedFeedFlowItem(durationLimit: requestDurationLimit) }',
                      '.filter { seenKeys.insert($0.identityKey).inserted }'))
  check.call('pagination', "#{name}: empty source or unchanged source cursor ends scan",
             ordered?(body, 'guard let pageLastIdx = sourceItems.last?.idx else {',
                      'reachedEnd = true', 'break', 'nextSourceIdx = pageLastIdx',
                      'if nextSourceIdx == requestedSourceIdx {', 'reachedEnd = true', 'break'))
  check.call('pagination', "#{name}: cancellation checked before request, after request and before committing state",
             ordered?(body, 'try Task.checkCancellation()', 'await ApiRequest.getFeeds(',
                      'try Task.checkCancellation()', 'pagesScanned += 1',
                      'try Task.checkCancellation()', 'lastSourceIdx = nextSourceIdx',
                      'seenItemKeys = seenKeys', 'hasMore = !reachedEnd'))
end
more = method_source(featured, 'loadMoreItems')
check.call('pagination', 'append source retains cursor/dedup and respects exhausted source',
           ordered?(more, 'guard hasMore else { return [] }',
                    'var nextSourceIdx = lastSourceIdx', 'var seenKeys = seenItemKeys',
                    'ApiRequest.getFeeds(lastIdx: nextSourceIdx ?? 0)'))

load = method_source(browser, 'loadMoreItemsIfNeeded')
check.call('pagination', 'one in-flight append and shared list/player trailing threshold',
           ordered?(load, 'guard !isLoading else { return }',
                    'let activeIndex = max(focusedIndex, sequenceProvider.currentIndex)',
                    'guard items.count < targetCount || items.count - activeIndex - 1 < dataSource.trailingPrefetchTargetCount else { return }',
                    'isLoading = true'))
check.call('pagination', 'stale append result cannot publish or clear newer load handle',
           ordered?(load, 'if generation == loadGeneration {', 'isLoading = false',
                    'loadMoreTask = nil', 'loadMoreTask = task', 'let appended = try await task.value',
                    'guard !Task.isCancelled, generation == loadGeneration else { return }',
                    'appendLoadedItems(appended)'))
refresh = method_source(browser, 'refreshFromStart')
check.call('pagination', 'refresh validates cancellation/generation before publishing',
           ordered?(refresh, 'await dataSource.refreshFromStart(',
                    'guard !Task.isCancelled, generation == loadGeneration else { return }',
                    'applyFreshItems(refreshedItems)'))
append = method_source(browser, 'appendLoadedItems')
check.call('pagination', 'browser dedups identities before appending identical batch to existing provider',
           ordered?(append, 'var seen = Set(items.map(\.identityKey))',
                    'let deduped = appended.filter { seen.insert($0.identityKey).inserted }',
                    'guard !deduped.isEmpty else { return }', 'items.append(contentsOf: deduped)',
                    'sequenceProvider.append(deduped.map(\.playInfo))') &&
             !append.include?('VideoSequenceProvider('))
provider = method_source(browser, 'configureSequenceProvider')
check.call('pagination', 'provider need-more callback uses weak owner and same loading coordinator',
           ordered?(provider, 'sequenceProvider.onNeedMore = { [weak self] in',
                    'await self?.loadMoreItemsIfNeeded('))
reload = method_source(browser, 'reloadData')
check.call('pagination', 'reload invalidates old tasks and resets source/selection/provider',
           ordered?(reload, 'loadGeneration += 1', 'dataLoadTask?.cancel()',
                    'loadMoreTask?.cancel()', 'dataSource.reset()',
                    'suspendPreview(cancelWarmups: true)', 'items = []',
                    'focusedIndex = 0', 'lastPlayedItemIdentity = nil',
                    'configureSequenceProvider(with: [])'))

schedule = method_source(browser, 'schedulePreview')
check.call('preview', 'switch cancels old preview/warmup and removes old child before scheduling',
           ordered?(schedule, 'previewTask?.cancel()', 'playbackWarmupTask?.cancel()',
                    'await mediaWarmupManager.cancelAll()', 'removePreviewController()',
                    'previewTask = Task { [weak self] in'))
check.call('preview', 'one-second dwell installs current preview before neighboring preloads',
           browser.match?(/preloadDelayNs:\s*UInt64\s*=\s*1_000_000_000\b/) &&
             ordered?(schedule, 'Task.sleep(nanoseconds: preloadDelayNs)',
                      'guard !Task.isCancelled else { return }',
                      'self.installPreviewController(for: item)',
                      'await playContextCache.preload(playInfo: neighbor, mode: .preview)'))
check.call('preview', 'installation rejects cancelled, presented, offscreen or superseded selection',
           ordered?(schedule, 'await MainActor.run {', 'guard !Task.isCancelled,',
                    'self.presentedViewController == nil', 'self.isViewLoaded',
                    'self.view.window != nil', 'self.items.indices.contains(self.focusedIndex)',
                    'self.items[self.focusedIndex] == item', 'self.installPreviewController(for: item)'))
suspend = method_source(browser, 'suspendPreview')
check.call('preview', 'suspension clears preview handle and conditionally cancels warmups',
           ordered?(suspend, 'previewTask?.cancel()', 'previewTask = nil',
                    'removePreviewController()', 'if cancelWarmups {',
                    'playbackWarmupTask?.cancel()', 'playbackWarmupTask = nil',
                    'await mediaWarmupManager.cancelAll()'))
check.call('preview', 'ordinary disappearance cancels warmups but full-screen handoff preserves them',
           method_source(browser, 'viewWillDisappear').include?('suspendPreview(cancelWarmups: !isPresentingFeedFlow)') &&
             method_source(browser, 'handleAppWillResignActive').include?('suspendPreview(cancelWarmups: true)'))

install = method_source(browser, 'installPreviewController')
check.call('native', 'preview uses existing native player/cache, explicitly unmuted',
           ordered?(install, 'VideoPlayerViewController(playInfo: item.playInfo,',
                    'playMode: .preview,', 'playContextCache: playContextCache,', 'previewMuted: false)'))
check.call('native', 'preview has proper child containment and cannot receive input',
           ordered?(install, 'addChild(controller)', 'previewHostView.addSubview(controller.view)',
                    'controller.didMove(toParent: self)', 'controller.view.isUserInteractionEnabled = false'))
check.call('native', 'all preview callbacks weakly capture and reject replaced controller',
           %w[onLoadFailure onPlaybackStarted onPlaybackEnded].all? { |callback|
             body = install[/controller\.#{callback} = \{.*?\n        }/m]
             body && body.include?('[weak self, weak controller]') &&
               body.include?('guard let self, let controller, self.previewController === controller else { return }')
           })
check.call('native', 'media warmup starts only on playback-start callback',
           ordered?(install, 'controller.onPlaybackStarted =',
                    'self.revealPreviewPlaybackStarted(controller: controller)',
                    'await self?.warmupPlaybackMedia(for: item)'))
remove = method_source(browser, 'removePreviewController')
progress = browser[/private func bindPreviewProgress\(.*?^    \}/m]
check.call('preview', 'progress rebinds on player replacement independently of the first frame',
           ordered?(install, 'previewController = controller',
                    'controller.playerVC.observe(\\.player, options: [.initial, .new])',
                    'self.previewController === controller', 'self.bindPreviewProgress(to: playerVC.player)') &&
             !install[/controller\.onPlaybackStarted = \{.*?^        \}/m].include?('addPeriodicTimeObserver') &&
             progress && ordered?(progress, 'removeTimeObserver', 'progressObserver = nil',
                                 'addPeriodicTimeObserver', 'self.previewController?.playerVC.player === player',
                                 'self.updatePreviewProgress(player: player)') &&
             ordered?(remove, 'previewPlayerObservation = nil', 'bindPreviewProgress(to: nil)', 'stopPlayback()'))
check.call('preview', 'timeout clears loading, displays a message and tears down stalled preview',
           ordered?(install, 'Task.sleep(for: .seconds(25))',
                    'self.displayState.isLoading else { return }',
                    'self.displayState.isLoading = false',
                    'self.displayState.message = self.displayState.previewHint',
                    'self.removePreviewController()') && remove.include?('previewTimeoutTask?.cancel()'))
play_plugin = File.read(File.join(root, 'BilibiliLive/Component/Video/Plugins/BVideoPlayPlugin.swift'))
%w[playerDidEnd playerWillCleanUp playerDidDismiss].each do |name|
  check.call('history', "#{name} reports progress before playback is replaced or dismissed",
             method_source(play_plugin, name).include?('reportProgress(player:'))
end
check.call('history', 'preview reporting stays disabled and invalid progress is rejected',
           ordered?(method_source(play_plugin, 'reportProgress'),
                    'guard reportWatchHistory else { return }',
                    'guard seconds.isFinite, seconds > 0 else { return }',
                    'WebRequest.reportWatchHistory('))
factory = File.read(File.join(root, 'BilibiliLive/Component/Video/PlayerMediaWarmup.swift'))
check.call('preview', 'unavailable streams fail before AVAsset starts waiting',
           ordered?(factory, 'guard delegate.httpPort > 0 else {', 'throw ',
                    'asset.resourceLoader.setDelegate(', 'asset.load(.isPlayable)'))
check.call('native', 'teardown clears callbacks, stops playback and removes containment',
           ordered?(remove, 'previewController?.onPlaybackStarted = nil',
                    'previewController?.onLoadFailure = nil', 'previewController?.stopPlayback()',
                    'previewController?.willMove(toParent: nil)', 'previewController?.view.removeFromSuperview()',
                    'previewController?.removeFromParent()', 'previewController = nil'))

entry = method_source(browser, 'enterFlow')
check.call('handoff', 'entry records selection and reads preview time before stopping preview',
           ordered?(entry, 'guard items.indices.contains(index) else { return }',
                    'isPresentingFeedFlow = true', 'sequenceProvider.setCurrentIndex(index)',
                    'lastPlayedItemIdentity = items[index].identityKey',
                    'let startTimeOverride = previewStartTimeForFlowEntry(at: index)',
                    'suspendPreview(cancelWarmups: false)'))
check.call('handoff', 'full-screen native player receives same cache/warmup/provider and start time',
           ordered?(entry, 'VideoPlayerViewController(playInfo: items[index].playInfo,',
                    'playMode: .feedFlow,', 'playContextCache: playContextCache,',
                    'mediaWarmupManager: mediaWarmupManager,', 'startTimeOverride: startTimeOverride)',
                    'player.sequenceProvider = sequenceProvider', 'present(player, animated: true)'))
check.call('handoff', 'weak playback-change and dismiss callbacks update browser selection',
           ordered?(entry, 'player.onPlayInfoChanged = { [weak self] info in',
                    'self?.updateSelectionFromPlayInfo(info)',
                    'player.onDismissWithPlayInfo = { [weak self] info in',
                    'self?.applyReturnedPlaybackSelection(info)'))
check.call('handoff', 'preview start time requires matching content identity',
           ordered?(method_source(browser, 'previewStartTimeForFlowEntry'),
                    'FeedFlowItem.identityKey(for: previewController.currentPlayInfo) == items[index].identityKey',
                    'return nil', 'return previewController.currentPlaybackTimeInSeconds()'))
check.call('handoff', 'return resolves last playback identity before clamped provider fallback',
           ordered?(method_source(browser, 'resolvedSelectionIndex'),
                    'guard !items.isEmpty else { return nil }',
                    '$0.identityKey == lastPlayedItemIdentity', 'return matchedIndex',
                    'return min(sequenceProvider.currentIndex, items.count - 1)'))
check.call('handoff', 'dismiss synchronizes only when browser visible and modal is gone; appearance retries',
           ordered?(method_source(browser, 'applyReturnedPlaybackSelection'),
                    'updateSelectionFromPlayInfo(playInfo)',
                    'guard isViewLoaded, view.window != nil, presentedViewController == nil else { return }',
                    'syncSelectionFromSequenceProvider()') &&
             ordered?(method_source(browser, 'viewDidAppear'), 'isPresentingFeedFlow = false',
                      'guard !autoReloadIfNeeded() else { return }',
                      'syncSelectionFromSequenceProvider()', 'resumePreviewIfNeeded()'))

setup = method_source(browser, 'setupUI')
check.call('display', 'immersive boundary navigation explicitly reaches tabs and sidebar',
           screen.include?('publisher(for: EVENT_COLLECTION_TO_TOP)') &&
             screen.include?('item.identityKey == state.items.first?.identityKey') &&
             setup.include?('(self.parent as? SegmentViewController)?.focusTopTabs()') &&
             setup.include?('EVENT_COLLECTION_TO_SHOW_MENU'))
check.call('display', 'list uses one header inset without duplicate fade margins',
           screen.include?('state.safeAreaInsets.top + SidebarMenuMetrics.topInset') &&
             screen.include?('.scrollViewportFade(reservesVerticalSpace: false)') &&
             !screen.include?('state.safeAreaInsets.top + 170'))
check.call('display', 'SwiftUI hosting is installed above native preview with weak event callbacks',
           ordered?(setup, 'view.addSubview(previewHostView)',
                    'UIHostingController(rootView: FeedFlowScreen(', 'state: displayState,',
                    'onSelect: { [weak self] in self?.selectItem(identity: $0) }',
                    'onFocus: { [weak self] in self?.focusItem(identity: $0) }',
                    'onItemAppeared: { [weak self] in self?.itemAppeared(identity: $0) }',
                    'addChild(host)', 'view.addSubview(host.view)', 'host.didMove(toParent: self)'))
check.call('display', 'no legacy collection, cell, labels, image views or activity indicator in browser',
           !browser.match?(/UICollectionView|FeedFlowListCell|UILabel|UIImageView|UIActivityIndicatorView|CAGradientLayer/) &&
             !File.exist?(File.join(directory, 'FeedFlowListCell.swift')))
check.call('display', 'observable state contains display data, not source/provider/player ownership',
           state.include?('@MainActor final class FeedFlowDisplayState: ObservableObject') &&
             state.include?('@Published var items: [FeedFlowItem]') &&
             !state.match?(/FeedFlowDataSource|VideoSequenceProvider|VideoPlayerViewController|PlayContextCache|Task</))
check.call('display', 'real lazy SwiftUI buttons use stable content identities and accessible labels',
           ordered?(screen, 'LazyVStack(spacing: SidebarMenuMetrics.rowSpacing)', 'ForEach(state.items, id: \\.identityKey)',
                    'Button { onSelect(item.identityKey) }', '.focused($focusedIdentity, equals: item.identityKey)',
                    '.accessibilityIdentifier("feedFlow.item.\\(item.identityKey)")',
                    '.accessibilityLabel(item.title)', '.accessibilityValue(item.metaText)'))
check.call('display', 'row height/spacing preserved with controlled focus scale and clipping margin',
           screen.include?('.frame(width: 442, height: 108)') &&
             screen.include?('.modifier(SidebarDrawerRowStyle(focused: focused, cornerRadius: 18))') &&
             screen.include?('.modifier(SidebarDrawerSurface())') &&
             !screen.include?('private var rowBackground') &&
             screen.include?('.feedContextMenu { contextActions(item.identityKey) }') &&
             screen.include?('.padding(.horizontal, SidebarMenuMetrics.horizontalInset)') &&
             screen.include?('.padding(.vertical, SidebarMenuMetrics.inset)') &&
             screen.include?('.scrollClipDisabled()') && setup.include?('host.view.clipsToBounds = false'))
check.call('display', 'cover images reuse cancellable cache helper and explicit downsampling sizes',
           screen.include?('CachedRemoteImage(url: state.coverURL, downsampleSize: geometry.size,') &&
             screen.include?('CachedRemoteImage(url: item.coverURL, downsampleSize: CGSize(width: 288, height: 176),'))
check.call('display', 'cover/loading/gradients/preview text are SwiftUI and non-interactive',
           screen.include?('.opacity(state.showsCover ? 1 : 0)') &&
             screen.scan('LinearGradient(').length >= 3 &&
             screen.include?('if state.isLoading {') && screen.include?('ProgressView()') &&
             !screen.include?('Text(state.previewTitle)') && !screen.include?('Text(state.previewMeta)') &&
             !screen.include?('Text(state.previewHint)') && screen.include?('.allowsHitTesting(false)'))
sync = method_source(browser, 'syncSelectionFromSequenceProvider')
check.call('display', 'data sync restores identity/scroll without unconditional focus stealing',
           ordered?(sync, 'displayState.selectedIdentity = items[targetIndex].identityKey',
                    'displayState.scrollRequest += 1', 'schedulePreview(for: items[targetIndex])',
                    'if shouldRestoreListFocus || listHasFocus {', 'requestListFocus()') &&
             !method_source(browser, 'applyFreshItems').include?('requestListFocus()'))
check.call('display', 'explicit focus requests require visible non-modal browser',
           ordered?(method_source(browser, 'requestListFocus'),
                    'guard isViewLoaded, view.window != nil, presentedViewController == nil else { return }',
                    'shouldRestoreListFocus = false', 'displayState.focusRequest += 1'))
check.call('display', 'full-screen return and in-list reload retain focus-restoration intent',
           entry.include?('shouldRestoreListFocus = true') &&
             reload.include?('shouldRestoreListFocus = shouldRestoreListFocus || listHasFocus'))
focus = method_source(browser, 'focusItem')
check.call('display', 'row focus updates sequence but same identity does not restart preview dwell',
           ordered?(focus, 'items.firstIndex(where: { $0.identityKey == identity })',
                    'focusedIndex = index', 'displayState.selectedIdentity = identity',
                    'sequenceProvider.setCurrentIndex(focusedIndex)',
                    'if scheduledPreviewIdentity != identity {', 'schedulePreview(for: items[focusedIndex])') &&
             suspend.include?('scheduledPreviewIdentity = nil'))
check.call('display', 'focus and final-four-row appearances still trigger shared pagination',
           ordered?(focus, 'if items.count - focusedIndex - 1 < dataSource.trailingPrefetchTargetCount',
                    'await loadMoreItemsIfNeeded(targetCount: dataSource.trailingPrefetchTargetCount,') &&
             ordered?(method_source(browser, 'itemAppeared'), 'index >= items.count - 4',
                      'await loadMoreItemsIfNeeded(targetCount: dataSource.trailingPrefetchTargetCount,') &&
             screen.include?('onItemAppeared(item.identityKey)'))
check.call('display', 'scroll restoration and lazy-row focus materialization are separate requests',
           ordered?(screen, '.onChange(of: state.scrollRequest)', 'proxy.scrollTo(identity, anchor: .center)',
                    '.onChange(of: state.focusRequest)', 'pendingFocusIdentity = identity',
                    'proxy.scrollTo(identity, anchor: .center)', 'focusedIdentity = identity') &&
             screen.include?('if pendingFocusIdentity == item.identityKey { focusedIdentity = item.identityKey }'))
warmup = method_source(browser, 'warmupPlaybackMedia')
check.call('native', 'warmup remains regular-context then native media preparation, cancellable at each await',
           ordered?(warmup, 'guard !Task.isCancelled else { return }',
                    'playContextCache.preload(playInfo: info, mode: .regular)',
                    'guard !Task.isCancelled else { return }', 'mediaWarmupManager.preload(playInfo: info)'))
check.call('native', 'optional preview controller assignment has explicit Void animation closure',
           ordered?(method_source(browser, 'restorePreviewPlaceholder'),
                    'let animations: () -> Void = {', 'self.previewController?.view.alpha = 0',
                    'UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseInOut, animations: animations)'))

check.call('display', 'collapsed preview uses a focusable region and directional video selection',
           screen.include?('.focused($focusedIdentity, equals: previewFocusIdentity)') && !screen.include?('Image(systemName: "list.bullet")') &&
             screen.include?('if direction == .up { onStep(-1) }') &&
             screen.include?('if direction == .down { onStep(1) }'))
check.call('display', 'preview auto-collapses five seconds after playback reveal without stealing tab focus',
           ordered?(screen, '.task(id: state.showsCover)',
                    'guard !state.showsCover else { return }',
                    'Task.sleep(for: .seconds(5))',
                    'guard !Task.isCancelled, !state.showsCover else { return }',
                    'focusCollapsedPreview = focusedIdentity != nil', 'listCollapsed = true'))
check.call('display', 'preview selection bounds and stale pagination results are guarded',
           browser.include?('displayState.selectedIdentity == identity, items.indices.contains(target)'))
check.call('display', 'bottom metadata is a non-interactive single line with trailing truncation',
           screen.include?('Text(item.ownerName)') && screen.include?('.lineLimit(1).truncationMode(.tail)') &&
             screen.include?('.accessibilityIdentifier("feedFlow.footer")'))
puts "SUMMARY: #{counts.map { |group, count| "#{group}=#{count}" }.join(', ')}; #{failures.length} failed"
abort 'FAIL: leaving immersive preview must clear metadata as well as media' unless suspend.include?('await playContextCache.cancelAll()')
abort 'FAIL: memory pressure must release warmup caches' unless method_source(browser, 'didReceiveMemoryWarning').include?('await playContextCache.cancelAll()')
puts 'NOTE: static source contracts only; no Swift execution or proof of focus, timing, cancellation races, audio, playback or network behavior.'
puts 'NOTE: equivalent method/ownership refactors may need reviewed predicate updates; do not replace this baseline with duplicated Ruby business logic.'
abort "FAIL: #{failures.length} feed-flow contract(s)" unless failures.empty?
