import AppAnalytics
import AlkuGram
import Cocoa
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public enum StoryModalController<Context: AccountContextProtocol> {
    public static func make(context: Context, stories: StoryContentContext, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
        guard let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance) else { return nil }
        let screen = StoryViewerLoomLibrary.make(context: context, stories: stories, initialId: initialId, analyticsContext: analyticsContext)
        return LoomScreens.make(
            .bundled(id: "stories.viewer", bundle: .module),
            environment: environment,
            account: context,
            state: screen.state,
            libraries: screen.libraries,
            media: screen.media,
            layers: screen.layers,
            images: screen.images,
            modal: screen.modal,
            presentation: darkAppearance,
            meta: screen.meta,
            onClose: screen.onClose
        ) as? ModalViewController
    }

    public static func ShowStories(context: Context, isHidden: Bool, initialId: StoryInitialIndex?, singlePeer: Bool = false, analyticsContext: AnalyticsContext? = nil) {
        alkuGramAskSpyStories(context: context, peerId: initialId?.peerId) {
            StoryViewerLoomLibrary.showStories(context: context, isHidden: isHidden, initialId: initialId, singlePeer: singlePeer, analyticsContext: analyticsContext, make: make)
        }
    }

    public static func ShowSingleStory(context: Context, storyId: StoryId, initialId: StoryInitialIndex?, readGlobally: Bool = true, emptyCallback: (() -> Void)? = nil, analyticsContext: AnalyticsContext? = nil) {
        alkuGramAskSpyStories(context: context, peerId: storyId.peerId) {
            StoryViewerLoomLibrary.showSingleStory(context: context, storyId: storyId, initialId: initialId, readGlobally: readGlobally, emptyCallback: emptyCallback, analyticsContext: analyticsContext, make: make)
        }
    }

    public static func ShowListStory(context: Context, listContext: StoryListContext, peerId: PeerId, initialId: StoryInitialIndex?, analyticsContext: AnalyticsContext? = nil) {
        alkuGramAskSpyStories(context: context, peerId: peerId) {
            StoryViewerLoomLibrary.showListStory(context: context, listContext: listContext, peerId: peerId, initialId: initialId, analyticsContext: analyticsContext, make: make)
        }
    }
}

/// AlkuGram: before someone else's stories, offers Spy Mode (the core then keeps the views on this device,
/// `AlkuGramStorySpy`), unless it is on already or "Ask Before Stories" is off. Same choice as on iOS.
private func alkuGramAskSpyStories<C: AccountContextProtocol>(context: C, peerId: PeerId?, open: @escaping () -> Void) {
    let settings = AlkuGramSettingsStore.shared.current
    guard !settings.spyMode, settings.askSpyStories, let peerId, peerId != context.peerId else {
        open()
        return
    }
    let alert = NSAlert()
    alert.messageText = alkuL("Смотреть незаметно?", "Watch secretly?")
    alert.informativeText = alkuL("Включить Spy-режим? Автор не увидит, что вы смотрели историю.", "Turn on Spy Mode? The author won’t see that you viewed the story.")
    alert.addButton(withTitle: alkuL("Смотреть незаметно", "Watch Secretly"))
    alert.addButton(withTitle: alkuL("Смотреть обычно", "Watch Normally"))
    alert.addButton(withTitle: alkuL("Обычно и больше не спрашивать", "Normally, Don’t Ask Again"))
    let response = alert.runModal()
    switch response {
    case .alertFirstButtonReturn:
        AlkuGramSettingsStore.shared.update { var s = $0; s.spyMode = true; return s }
    case .alertThirdButtonReturn:
        AlkuGramSettingsStore.shared.update { var s = $0; s.askSpyStories = false; return s }
    default:
        break
    }
    open()
}
