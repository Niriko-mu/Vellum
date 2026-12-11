import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import '../theme/vellum_theme.dart';
import 'reader_chrome.dart';
import 'reader_gestures.dart';
import 'reader_models.dart';
import 'reader_selection.dart';
import 'tts_audio_handler.dart';
import '../services/tts_text.dart' show sentenceAt;

import 'reader_page_state.dart';
import 'reader_page_state_pagination.dart';
import 'reader_page_state_surface_rendering.dart';
import 'reader_page_turn.dart';
import '../theme/app_motion.dart';

extension ReaderPageGestures on ReaderPageState {
  Widget bookmarkPullIndicator(BuildContext context) {
    final threshold = ReaderGestures.bookmarkPullThreshold;
    final progress = (pullDownDistance / threshold).clamp(0.0, 1.2);
    final armed = pullDownDistance >= threshold;
    final already = isCurrentViewBookmarked;
    final label = already
        ? (armed ? '松开取消书签' : '下拉取消书签')
        : (armed ? '松开添加书签' : '下拉添加书签');
    return BookmarkRibbon(
      surface: backgroundFor(context),
      progress: progress,
      armed: armed,
      alreadyBookmarked: already,
      label: label,
    );
  }

  Color backgroundFor(BuildContext context) =>
      background ??
      (CupertinoTheme.of(context).brightness == Brightness.dark
          ? VellumTheme.readerNight
          : VellumTheme.readerWhite);
  bool isScrollIdle() => true;
  void handleReaderPointerMove(PointerMoveEvent event) {
    final down = readerPointerDownPosition;
    if (down == null) return;
    // Only treat a clear intentional slide as "dismiss chrome". A 18px
    // threshold made every careful tap near a button feel broken.
    //
    // The dismissal itself is deferred to the release: hiding the menu rebuilds
    // the whole reader (menu, chrome, body), and doing that on a pointer move
    // dropped the first frames of the turn that same move had just started.
    if (showControls) {
      final dx = event.position.dx - down.dx;
      final dy = event.position.dy - down.dy;
      if (dx * dx + dy * dy > 72 * 72) {
        chromeDismissPending = true;
      }
    }
    final atTop =
        readingMode != ReadingMode.scroll ||
        (!scrollController.hasClients || scrollController.offset <= 2);
    if (!atTop) {
      if (pullDownDistance != 0) {
        refresh(() => pullDownDistance = 0);
      }
      return;
    }
    final dy = event.position.dy - down.dy;
    final dx = event.position.dx - down.dx;
    // A deliberate downward bookmark pull owns this gesture. Interrupt the
    // PageView as soon as the vertical intent is clear so a slight diagonal
    // movement cannot turn the page underneath the bookmark interaction.
    if (readingMode == ReadingMode.page &&
        !pointerLooksLikeSelection &&
        dy > 18 &&
        dy > dx.abs() * 1.25) {
      bookmarkPullInProgress = true;
      restorePageAfterBookmarkPull();
    }
    // Once a turn drag is active, keep following the finger even if the
    // long-press selection timer fires — freezing mid-swipe left the page
    // stuck in the middle of the screen.
    if (readingMode == ReadingMode.page &&
        (dragTurn || !pointerLooksLikeSelection) &&
        !bookmarkPullInProgress &&
        !coverJumping &&
        !slideBusy) {
      updateDragTurn(dx);
    }
    // No page in that direction: the paper gives way instead of ignoring the
    // hand, so the boundary is a boundary the reader can feel.
    if (!dragTurn) updateEdgePull(dx);
    // Bookmark pull is vertical; a turn drag must not also rebuild the page
    // for a meaningless `pullDownDistance` tick (that was drag stutter).
    if (dragTurn || bookmarkPullInProgress) return;
    final next = dy > 0 ? dy : 0.0;
    if ((next - pullDownDistance).abs() > 0.5) {
      refresh(() => pullDownDistance = next);
    }
  }

  void restorePageAfterBookmarkPull() {
    if (readingMode != ReadingMode.page ||
        !pageController.hasClients ||
        pageCount <= 0) {
      return;
    }
    final page = pageBeforePointerDown.clamp(0, pageCount - 1);
    pageController.jumpToPage(page);
    if (currentPage != page) {
      refresh(() {
        currentPage = page;
        requestedPage = page;
      });
    }
  }

  /// Begin/update a finger-driven page turn. Progress maps 1:1 to drag
  /// distance so the overlay follows the hand instead of playing a canned
  /// animation only after release.
  ///
  /// Updates write straight into [coverAnim] (the overlay's listenable) and
  /// skip the page-level [setState]: a full rebuild per pointer-move is what
  /// made the turn stutter mid-drag. Only the start/reverse paths need a
  /// rebuild, to mount or retarget the overlay.
  void updateDragTurn(double dx) {
    // 无动画 has nothing to follow. The swipe jumps on release through the
    // ordinary tap path; painting a cover turn here would contradict the style
    // the reader chose.
    if (pageTurnStyle == PageTurnStyle.none) return;
    const intent = ReaderPageTurn.intent;
    if (!dragTurn) {
      if (dx.abs() < intent) return;
      var totalPages = pageCount;
      if (totalPages <= 0) return;
      var from = currentPage.clamp(0, totalPages - 1);
      var to = dx < 0 ? from + 1 : from - 1;
      if (to < 0 && dx > 0) {
        // Rightward drags from the first page of an anchored deep window need
        // the same bounded predecessor materialisation as screen taps.
        final prepared = preparePreviousPage();
        if (prepared == null) return;
        totalPages = pageCount;
        from = prepared;
        to = from - 1;
      }
      if (to < 0 || to >= totalPages) return;
      if (!pager.fullyPaginated && to >= pager.pageCount - 1) {
        pager.paginateUntilPages(to + 2);
      }
      coverAnim.stop();
      // A turn starting after an edge pull takes the edge back at once.
      edgeAnim.value = 0;
      dragTurn = true;
      dragCommitted = false;
      dragFromPage = from;
      dragToPage = to;
      dragProgress = 0;
      dragLastTravel = 0;
      dragLastMicros = DateTime.now().microsecondsSinceEpoch;
      dragVelocity = 0;
      coverFromPage = from;
      coverToPage = to;
      requestedPage = to;
      coverAnim.value = 0;
      refresh(() {});
      return;
    }
    var from = dragFromPage;
    var to = dragToPage;
    if (from == null || to == null) return;
    final width = MediaQuery.sizeOf(context).width;
    final span = width == 0 ? 1.0 : width;
    // +travel = moving toward [to].
    var travel = (to > from ? -dx : dx);
    // Finger crossed back through the origin: reverse the turn target so the
    // page tracks the hand instead of pinning progress at 0.
    if (travel < -intent && dragProgress <= 0.02) {
      final oldFrom = from;
      from = to;
      to = oldFrom;
      dragFromPage = from;
      dragToPage = to;
      coverFromPage = from;
      coverToPage = to;
      requestedPage = to;
      travel = -travel;
      dragLastTravel = travel;
      refresh(() {});
    }
    final p = ReaderPageTurn.progressFor(travel, span);
    final now = DateTime.now().microsecondsSinceEpoch;
    final dt = (now - dragLastMicros) / 1e6;
    // Two move events can arrive in the same frame, making dt ~0 and the
    // instantaneous speed meaningless. Such a sample would decide a page turn
    // on its own; keep the previous estimate instead. The low-pass keeps one
    // jittery event from flipping the release either.
    if (dt >= .004) {
      final instant = (travel - dragLastTravel) / dt;
      dragVelocity = (dragVelocity + instant * 2) / 3;
      dragVelocity = dragVelocity.clamp(-12000.0, 12000.0);
    }
    dragLastTravel = travel;
    dragLastMicros = now;
    dragProgress = p;
    // The overlay listens to [coverAnim]; assigning value notifies it and
    // repaints just the turn layer, not the whole reader page.
    if (coverAnim.value != p) {
      coverAnim.value = p;
    }
  }

  void cancelDragTurn() {
    dragCommitted = false;
    dragTurn = false;
    dragFromPage = null;
    dragToPage = null;
    dragProgress = 0;
    dragVelocity = 0;
    coverFromPage = null;
    coverToPage = null;
  }

  /// Releases a finger-driven turn: finish past the commit threshold (or a
  /// flick), otherwise spring back. Always settles — never parks the overlay
  /// mid-screen.
  void endDragTurn() {
    if (!dragTurn) return;
    final from = dragFromPage;
    final to = dragToPage;
    final progress = dragProgress;
    // Velocity is sampled per move event, so a finger that travelled fast and
    // then stopped before lifting still reports the old speed. The decision
    // helper drops a sample older than its stale window: a parked page stays.
    final sinceMove =
        (DateTime.now().microsecondsSinceEpoch - dragLastMicros) / 1e6;
    final velocity = dragVelocity;
    dragTurn = false;
    if (from == null || to == null) {
      cancelDragTurn();
      settleEdge();
      return;
    }
    final commit = ReaderPageTurn.commits(
      progress: progress,
      velocity: velocity,
      sinceLastMove: sinceMove,
    );
    // A committed drag is a page turn like any other.
    if (commit) onPageTurned();

    if (!commit && progress <= .01) {
      cancelDragTurn();
      settleEdge();
      refresh(() {
        currentPage = from;
        requestedPage = from;
      });
      return;
    }

    // Reduced motion: a released drag must not keep sliding after the finger
    // is gone. Commit or cancel instantly, which is the same outcome the settle
    // animates towards.
    if (MediaQuery.disableAnimationsOf(context)) {
      coverFromPage = from;
      coverToPage = to;
      if (commit) {
        finishCoverTurn(to);
      } else {
        cancelDragTurn();
        refresh(() {
          currentPage = from;
          requestedPage = from;
        });
      }
      return;
    }

    // Keep dragCommitted on for the whole settle so the overlay reads
    // raw controller value (no curve jump at release).
    coverFromPage = from;
    coverToPage = to;
    requestedPage = commit ? to : from;
    coverAnim.stop();
    coverAnim.value = progress.clamp(0.0, 1.0);
    dragCommitted = true;
    refresh(() {});

    final end = commit ? 1.0 : 0.0;
    if (coverAnim.value == end) {
      dragCommitted = false;
      if (commit) {
        finishCoverTurn(to);
      } else {
        cancelDragTurn();
        refresh(() {
          currentPage = from;
          requestedPage = from;
        });
      }
      return;
    }

    // The curve belongs here, not in the overlay. `animateTo` defaults to
    // linear, so omitting it made a released drag glide at constant speed while
    // the tap path eased out — the same page turn with two different motions.
    // The overlay reads the raw controller value (see ReaderCoverTurnOverlay)
    // so the curve is applied exactly once. The duration follows what is left
    // to travel, not a fixed budget: a drag released at 90% used to take the
    // same 250 ms as a tap starting from nothing, which read as the page
    // hesitating at the moment the finger left.
    coverAnim
        .animateTo(
          end,
          duration: ReaderPageTurn.settleDuration(
            (end - coverAnim.value).abs(),
            velocity: velocity,
          ),
          curve: AppMotion.settle,
        )
        .whenCompleteOrCancel(() {
          if (!mounted) return;
          if (dragTurn) return; // a newer drag took over
          dragCommitted = false;
          if (commit && coverAnim.isCompleted) {
            finishCoverTurn(to);
            return;
          }
          cancelDragTurn();
          refresh(() {
            currentPage = commit ? to : from;
            requestedPage = commit ? to : from;
          });
        });
  }

  /// Peels the paper's edge when the reader drags toward a page that does not
  /// exist.
  ///
  /// Without this the first and last page were simply deaf: the finger moved,
  /// nothing moved, and the reader could not tell a boundary from a dropped
  /// gesture. The give-way is written straight into [edgeAnim], so it costs a
  /// transform on the page layer instead of a rebuild.
  void updateEdgePull(double dx) {
    if (readingMode != ReadingMode.page ||
        pageTurnStyle == PageTurnStyle.none ||
        dragTurn ||
        bookmarkPullInProgress ||
        coverJumping ||
        slideBusy ||
        pageCount <= 0) {
      return;
    }
    if (dx.abs() < ReaderPageTurn.intent) {
      if (edgeAnim.value != 0) edgeAnim.value = 0;
      return;
    }
    final atStart = currentPage <= 0;
    final atEnd = currentPage >= pageCount - 1;
    // Only the direction with no page behind it yields.
    final travel = dx > 0 ? (atStart ? dx : 0.0) : (atEnd ? dx : 0.0);
    final next = ReaderPageTurn.edgeOffset(travel);
    if ((next - edgeAnim.value).abs() > 0.5) edgeAnim.value = next;
  }

  /// Lets the edge spring back after a release, a cancel, or a new turn.
  void settleEdge() {
    if (edgeAnim.value == 0) return;
    edgeAnim.animateTo(
      0,
      duration: ReaderPageTurn.settleDuration(
        edgeAnim.value.abs() / ReaderPageTurn.edgeMax,
      ),
      curve: AppMotion.settle,
    );
  }

  void handleReaderPointerUp(BuildContext context, PointerUpEvent event) {
    final pressedAt = readerPointerDownAt;
    final pressedPosition = readerPointerDownPosition;
    final selectionGesture =
        pointerLooksLikeSelection ||
        (lastSelectedText.isNotEmpty && pullDownDistance > 0);
    final wasBookmarkPull = bookmarkPullInProgress;
    if (wasBookmarkPull) restorePageAfterBookmarkPull();
    bookmarkPullInProgress = false;
    final wasDragTurn = dragTurn;
    if (wasDragTurn) {
      endDragTurn();
    }
    // A drag that never became a turn still leaves the paper's edge bent.
    settleEdge();
    if (chromeDismissPending) {
      chromeDismissPending = false;
      if (showControls) refresh(() => showControls = false);
    }
    readerPointerDownAt = null;
    readerPointerDownPosition = null;
    pointerLooksLikeSelection = false;
    if (pullDownDistance != 0) {
      refresh(() => pullDownDistance = 0);
    }
    // Drag-turn already resolved the gesture — do not also fire a tap/swipe.
    if (wasDragTurn) return;
    final size = MediaQuery.sizeOf(context);
    final beginsAtScrollTop =
        readingMode != ReadingMode.scroll ||
        (!scrollController.hasClients || scrollController.offset <= 2);
    final action = ReaderGestures.resolvePointerUp(
      downAt: pressedAt,
      downPosition: pressedPosition,
      upPosition: event.position,
      mode: readingMode,
      beginsAtScrollTop: beginsAtScrollTop,
      isIdle: isScrollIdle(),
      screenWidth: size.width,
      screenHeight: size.height,
      selectionGesture: selectionGesture,
    );
    dispatchTap(action, event.position);
  }

  /// While a listen session is armed, single taps wait out the double-tap
  /// window (200 ms, the reference reader's
  /// `key_audio_reader_double_click_interval_time`) so a second tap can speak
  /// the tapped sentence; otherwise the action runs immediately.
  void dispatchTap(ReaderTapAction action, Offset upPosition) {
    final listenArmed = ttsHandler?.hasBook ?? false;
    if (!listenArmed || action == ReaderTapAction.none) {
      runTap(action);
      return;
    }
    final pending = pendingTapPos;
    if (tapTimer != null &&
        pending != null &&
        (upPosition - pending).distance < 24) {
      tapTimer!.cancel();
      tapTimer = null;
      pendingTapPos = null;
      pendingTapAction = null;
      speakSentenceAt(upPosition);
      return;
    }
    tapTimer?.cancel();
    pendingTapPos = upPosition;
    pendingTapAction = action;
    tapTimer = Timer(AppGestureWindow.doubleTap, () {
      tapTimer = null;
      final deferred = pendingTapAction;
      pendingTapAction = null;
      pendingTapPos = null;
      if (deferred != null) runTap(deferred);
    });
  }

  void runTap(ReaderTapAction action) {
    switch (action) {
      case ReaderTapAction.none:
        break;
      case ReaderTapAction.toggleBookmark:
        performBookmarkPullToggle();
      case ReaderTapAction.toggleControls:
        refresh(() => showControls = !showControls);
      case ReaderTapAction.previousPage:
        changePage(context, -1);
      case ReaderTapAction.nextPage:
        changePage(context, 1);
    }
  }

  /// Double-tap listen: find the paragraph under the tap, ask its text layer
  /// for the character offset, and speak the containing sentence.
  void speakSentenceAt(Offset global) {
    final handler = ttsHandler;
    if (handler == null || !handler.hasBook) return;
    for (final key in paragraphKeys.values) {
      final paragraphContext = key.currentContext;
      if (paragraphContext == null) continue;
      final root = paragraphContext.findRenderObject();
      if (root is! RenderBox || !root.attached) continue;
      RenderBox? textBox;
      void hunt(RenderObject node) {
        if (textBox != null) return;
        if (node is RenderBox &&
            (node is RenderParagraph || node is RenderEditable)) {
          textBox = node;
          return;
        }
        node.visitChildren(hunt);
      }

      hunt(root);
      final box = textBox;
      if (box == null) continue;
      final origin = box.localToGlobal(Offset.zero);
      final local = global - origin;
      if (local.dy < -4 || local.dy > box.size.height + 4) continue;
      // SelectableText renders through RenderEditable (global hit test);
      // plain Text.rich through RenderParagraph (local).
      final position = box is RenderParagraph
          ? box.getPositionForOffset(local)
          : (box as RenderEditable).getPositionForPoint(global);
      final plain = box is RenderParagraph
          ? box.text.toPlainText()
          : (box as RenderEditable).plainText;
      final span = sentenceAt(plain, position.offset);
      if (span == null) continue;
      final sentence = plain.substring(span.start, span.end).trim();
      if (sentence.isEmpty) continue;
      handler.speakSentence(sentence);
      return;
    }
  }

  EditableTextContextMenuBuilder contextMenuForParagraph(int paragraphIndex) =>
      createReaderSelectionToolbar(
        bookId: bookId,
        bookTitle: widget.book.title,
        currentParagraph: () => paragraphIndex,
        notesLibrary: notesLibrary,
        onHighlight: toggleHighlight,
        onNoteSaved: loadNotes,
      );

  void handleSurfacePageChanged(int index) {
    // A finger-driven turn owns the page index until it settles: a jump issued
    // mid-drag (the anchored window preparing a predecessor) must not be
    // mistaken for the reader arriving on a new page.
    if (bookmarkPullInProgress || coverJumping || slideBusy || dragTurn) return;
    onPageTurned();
    refresh(() {
      currentPage = index;
      requestedPage = index;
    });
    maybeExtendPagination();
    scheduleSave();
  }
}
