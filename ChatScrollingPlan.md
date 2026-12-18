# Chat scrolling plan (BisquidBench)

Status: planning only, nothing implemented. Written 2026-12-18 against `0a5e230`.

## What is actually going on

1. **The whole chat re-renders every time the top message changes while you scroll.**
   `.onChange(of: topMessageID)` reads `topMessageID` inside `ChatWindow.body`
   (`ChatWindow.swift:121`), so the body depends on it. With `.scrollPosition(id:)` +
   `.scrollTargetLayout()`, that value changes every time a message boundary passes the top
   edge. Each change re-runs the entire body:
   - re-sorts all messages (`ChatWindow.swift:34`)
   - runs `sortedMessages.last(where:)` once per user row, which is O(N²) (`:77`)
   - re-runs every row's body, because rows take closures (`onRegenerate`, `onEdit`) that
     SwiftUI can't compare
   - re-runs `displayMarkdown` (em-dash and list-marker passes over the full text) for every
     assistant message

   This tracking was added in `fcf9965` (30 Apr), after the VStack switch in `9adc6bd` (15 Apr),
   when you measured about 40 fps. It's the main suspect for the drop to 12 fps, but that's not
   confirmed yet (see Phase 0).

2. **The whole chat also re-renders on every streamed token.**
   `ChatCache.swift:811` writes `chat.messages[assistantIndex] = updatedMessage` once per
   chunk. `Message` is a class, so the property writes above it already notify observers. The
   array write also invalidates everything that reads `chat.messages`: the full `ChatWindow`
   body (same cascade as #1) and `ChatBackground`.

3. **Textual creates rows empty and fills them one pass later.**
   `StructuredText` keeps the parsed string in `@State`, starts it as an empty
   `AttributedString()`, and parses in `.onChange(of: markup, initial: true)` (see
   `Textual/StructuredText/StructuredText.swift` in the package checkout). So a freshly
   created row is first laid out with no text and gets its real height afterwards. Any lazy
   container sees every new row grow after it's created, which makes LazyVStack's estimate
   corrections much worse than they would otherwise be. It also means the streaming row
   re-parses the whole message on every token.

4. **The keyboard jump has two causes, and both are real.**
   - (a) The `scrollPosition(id:)` binding keeps `topMessageID` at the top anchor and
     re-applies it when the viewport shrinks.
   - (b) The outer `GeometryReader` respects the keyboard safe area, so `geo.size.height`
     shrinks. The last message's `minHeight` (0.8× / 1.0× of the height, `:71`, `:78`)
     shrinks with it, so the content gets shorter, and near the end the scroll view clamps.

5. **Restoring after a rebuild only gets you to the right message, not the right spot.**
   Only the top message ID is stored, and it's restored to that message's top. In a long reply
   that can be thousands of points from where you were. It's also restored through the same
   binding that causes 4(a).

## Constraints

- A newly sent message is pinned to the top, and the reply streams below it. Keep this.
- No flipped or inverted scroll view. Besides the pin-to-top behaviour, macOS 15.6 is a
  target, and a flipped scroll view there reverses trackpad direction. Context-menu previews
  and selection loupes also come out flipped on iOS.
- The scroll position has to survive `UnifiedSplitView` switching between `ChatSplitView` and
  `NavigationSplitView`, which tears `ChatWindow` down. It also has to survive live window
  resizing and rotation.

## Phase 0: find out where the frames go (an evening, no architecture changes)

You run these on a device. Each one is a one-line toggle.

| # | Toggle | What it tells us |
|---|---|---|
| T1 | Remove `.scrollPosition(id:)` and `.onChange(of: topMessageID)`, then fling through a long chat | Whether finding #1 is the 12 fps |
| T2 | Comment out `ChatCache.swift:811` and stream a reply | Whether Observation still fires on an unmanaged `@Model Message` (the UI must still update), and FPS while generating |
| T3 | Instruments, SwiftUI template, on device, fling a long chat | How many times `ChatWindow.body` and `MessageModel.body` run, how long the updates take, and where the hitches are |
| T4 | Log `onGeometryChange` height in `MessageModel` | Confirms finding #3: rows first report a height with no text |
| T5 | Optional: turn off glass on user bubbles and the soft edge effect | Rules out the compositor (lesson from the earlier blur bug) |

**Gate:** if T1 alone brings scrolling back to full frame rate, Phase 1 fixes the reported
problem. Phase 2 is then about opening long chats quickly and keeping memory flat. It's still
worth doing, but it's less urgent.

## Phase 1: stop the cascades (keep the VStack; small and low-risk)

1. **`MessageRow`.** One row view per message that takes only values: the message reference,
   precomputed flags (`isTail`, `isLastUserMessage`, `isGenerating` for the last user row
   only) and the accent colours. Pass no closures. Actions go through a `ChatActions` object
   in the environment (regenerate or edit by message ID), created once. Make it `Equatable`
   and apply `.equatable()`. After this, a body re-run of `ChatWindow` no longer re-renders
   every row.
2. **Compute the flags once per pass, not once per row.** Keep `LoadedChat.messages` sorted
   (appends already arrive in order; insert in order on remote refresh) and drop the sort in
   the body.
3. **Streaming.** Remove the per-chunk array write if T2 confirms that's safe. Otherwise, give
   the in-flight message its own small `@Observable`. Either way, only the streaming row
   should be invalidated per token.
4. **Markdown.**
   - Cache the parsed result, keyed by `(message.id, text hash, suppressEmDashes)`, and hand
     it to Textual through a custom `MarkupParser` (the protocol is public) so a parse becomes
     a lookup. `displayMarkdown` moves into that cache.
   - Fork Textual (about two lines) so `StructuredText` seeds its `@State` from the parser in
     `init`. Rows then get their real height on the first pass. Phase 2 needs this, and it's
     worth sending upstream too.
   - Optionally, limit how often the streaming row re-parses (for example once per frame).
5. **Track the scroll position without invalidating anything.**
   - Remove the `scrollPosition(id:)` binding.
   - Record each row's frame in a named coordinate space on the content. Its
     `onGeometryChange` fires on layout changes, not on scroll.
   - Use `onScrollGeometryChange` to compute an anchor: message ID, offset into it in points,
     and offset as a fraction of its height.
   - Store the anchor in a per-conversation store marked `@ObservationIgnored`, so writing to
     it never re-runs a body.
6. **Keyboard.**
   - 4(a) goes away with the binding.
   - For 4(b), compute the tail reservation from a height that ignores the keyboard: measure
     with `.ignoresSafeArea(.keyboard)`, or freeze the value while the keyboard is up.
7. **Restore after a rebuild.** On appear, do a one-shot `ScrollPosition.scrollTo(y:)`
   computed from the stored anchor and the recorded frames. Check that a `ScrollPosition` set
   by `y` doesn't re-snap when the keyboard opens, the way the ID binding does.

**Expected result:** smooth scrolling and streaming at normal chat lengths, no keyboard jump,
and restores accurate to the paragraph. What remains is that opening a chat and its memory use
still grow with the chat's length, because everything is still laid out.

## Phase 2: virtualise with a windowed, anchored layout (pure SwiftUI)

**Core idea:** the scroll position is stored as "anchor message + offset", not as a raw content
offset. Everything above the anchor sits on an elastic reserve. Rows exist only for a window
around the viewport.

### Pieces

- **`ChatScrollEngine`**, one per conversation, held by `ChatCache` (outside the view tree,
  so it survives rebuilds). The values that change while scrolling are
  `@ObservationIgnored`. It holds:
  - a height cache: `[messageID: (height, widthKey)]`, where `widthKey` covers content
    width, `chatFontSize`, Dynamic Type and pencil mode
  - estimates for rows that have never been measured
  - the anchor: `id`, `Y` (its position in the content), offset and fraction
  - the window range
  - the last scroll offset and viewport size
  - per-row UI state (see below)
- **`AnchoredMessageLayout: Layout`**, which places only the window's rows:
  - The anchor row goes at `Y_a`.
  - Rows above it stack upward and rows below it stack downward, using real sizes measured
    in the same pass with `sizeThatFits`.
  - The reported content height is `Y_a` + the rows below + the bottom reserve. The top
    reserve is whatever is left above the first window row.
  - Write placements to the engine (a plain reference, never observed state) from
    `placeSubviews`.
- **Why nothing jumps:** if something above the anchor changes size, the reserve changes and
  the anchor stays where it is. That covers rows created on the way up, rows whose markdown
  arrived late, and reflow. It happens inside one layout pass, so there's no flicker and the
  scroll offset is never touched. Rows below the anchor grow downward, away from what you're
  reading.
- **Moving the window.** `onScrollGeometryChange` writes to the engine without observation.
  When the visible area comes within about one screen of either end of the window, the window
  is extended or trimmed, and the anchor is moved to the first visible row (which changes
  nothing on screen). Only window changes invalidate the list: about every few hundred
  points, not every frame. Because rows are `Equatable` from Phase 1, only new rows build.
  Opening a 500-message chat now parses about five rows instead of 500.
- **Reserve sizes.**
  - Rows already measured at this width use their cached height, which is exact.
  - Rows never measured use an estimate: character count against a width-based line
    estimate; collapsed user bubbles at a 173 cap; tool and thinking cards at their collapsed
    size; attachment strips at 136. Estimate slightly high.
- **The one correction that can't be avoided.** If you scroll continuously from the bottom to
  message 0 and the reserve was imperfect, you arrive with a leftover `L ≠ 0`.
  - Fix it by shifting the content by `−L` and the scroll offset by `−L` in the same
    transaction. Do this once scrolling settles (`onScrollPhaseChange` reports idle), because
    a programmatic scroll in SwiftUI probably stops momentum (unverified; the spike checks
    it).
  - Shrink `L` ahead of time by measuring rows above the window during idle frames. The
    height cache makes later visits exact.
  - Jumping straight to the top (status-bar tap, dragging the scroll indicator) doesn't hit
    this: message 0 is anchored at `y = 0`, and the error ends up below the anchor, where
    nobody sees it.
- **Pin to top.**
  - The layout computes the tail reservation exactly: the content below the last user message
    must be at least the viewport height (ignoring the keyboard) minus that message's height.
    This replaces the 0.8 / 1.0 guesses.
  - On send: append the message, then `withAnimation { position.scrollTo(y: Y_user − topInset) }`
    using the engine's placements. No ID binding or `scrollTargetLayout` is needed.
  - The reply grows downward into the reserved space. Nothing above it changes, so the pin
    holds.
- **Keyboard.** There's no ID binding anywhere, and the reservation ignores the keyboard. The
  keyboard therefore only moves the bottom edge of the viewport; the scroll offset stays the
  same and nothing moves.
- **Rebuilds and resizing.**
  - A new `ChatWindow` creates its `ScrollPosition` with its initial `y` taken from the
    engine. In the first pass, the layout places the anchor so the top of the viewport lands
    on the saved offset.
  - Choosing the anchoring mode:
    - In a pass where the width changed (rotation, Stage Manager, live resize on macOS),
      anchor by fraction of the anchor's height. The text reflows and the paragraph you were
      reading stays at the top.
    - Otherwise anchor by points, so a growing anchor (the streaming reply) grows downward.
- **Per-row state has to leave the rows.** Rows outside the window are destroyed, so their
  `@State` is lost: `MessageUser.isExpanded`, `ThinkingView.expandCOT` and
  `MessageModel.isToolbarExpanded`. Move these to `[messageID: MessageUIState]` in the engine.
  `MessageUser.naturalHeight` is also a two-pass measurement: replace it with a measuring
  `Layout`, or cache it.
- Pencil mode (only the last message) stays as it is.
- **Feature flag:** add `UseWindowedChatList` next to `EnableUIDebugControls`. The VStack
  path stays until the new one has earned its place.

### Phase 2a: spike before committing

Build a throwaway screen with 1,000 generated markdown messages, then check:

1. Hard fling upward through unmeasured rows: no visible shift.
2. `scrollTo(y:)` together with a layout change in one transaction: does it land in the same
   frame, and what happens to momentum?
3. Live resize on macOS and rotation on iPad keep the paragraph in place.
4. Keyboard up and down: nothing moves.
5. A custom `Layout` still works with `scrollEdgeEffectStyle`, `safeAreaInset` and
   `scrollDismissesKeyboard(.interactively)`.

If 1 or 2 fails, use the fallback.

### Fallback

Keep the same engine and the same anchored algorithm, but put them in a custom
`UICollectionViewLayout` with `UIHostingConfiguration` cells on iOS, iPadOS and visionOS.
There, corrections are a direct `contentOffset` assignment, which as far as I know keeps
momentum (the classic recentring trick). macOS keeps the SwiftUI path, where momentum is based
on event deltas, or moves to `NSTableView` later. The cost is a second code path and redoing
the scroll edge effect, safe-area bar and keyboard dismissal integration, which is why it's
the fallback.

## Considered and rejected

- **Flipped scroll view:** see Constraints.
- **`LazyVStack` + `defaultScrollAnchor(.bottom, for: .sizeChanges)`:** bottom anchoring is
  right for growth above the viewport but wrong for growth below it. A reply streaming in
  while you read history would push your view up. LazyVStack also offers no hook to absorb
  estimate errors, and finding #3 makes those errors frequent. Worth 30 minutes in the spike
  as a sanity check, not as the plan.
- **Keeping `ChatWindow`'s identity across the split-view switch:** the two containers are
  structurally different, so an engine stored outside the view is the reliable fix.

## Decisions for you

- **Keyboard opening while you're at the very bottom:** stay put (recommended; it matches
  pin-to-top), or follow the bottom?
- **Switching conversations:** keep "jump to latest" (current behaviour), or restore each
  chat's last position now that the engine makes it cheap?

## Order

Phase 0, then Phase 1 (ship it), then the 2a spike, then Phase 2 behind the flag, then remove
the VStack path.
