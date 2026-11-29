import SwiftUI

/// The reading screen: pages you swipe through, with Focus Mode, Magnifying Glass and a table of contents.
struct BookReaderView: View {
    let bookID: String
    /// A page id (`lesson/page`) to open on; nil resumes where the person stopped.
    let startPageID: String?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var systemTypeSize
    @State private var index = 0
    @State private var focus = false
    @State private var showContents = false
    @State private var started = false
    @State private var context = ReaderContext()
    @State private var isEditing = false
    @State private var hub = PageEditHub()
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmDeletePage = false
    @State private var editFailed = false

    var body: some View {
        if let book = environment.books.book(id: bookID), !book.isEmpty {
            reader(book)
        } else {
            EmptyStateView(
                systemImage: "book.closed",
                title: "No lessons yet",
                message: "Lessons are added to the app in updates."
            )
            .frame(maxHeight: .infinity)
            .background { ScreenBackdrop(style: .calm) }
        }
    }

    private func reader(_ book: Book) -> some View {
        let palette = Theme.Textbook.palette(for: book.subject)
        let direction: LayoutDirection = book.isRightToLeft ? .rightToLeft : .leftToRight
        let safeIndex = min(max(index, 0), book.pages.count - 1)
        return ZStack(alignment: .bottom) {
            palette.paper.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(book.pages.indices, id: \.self) { i in
                    BookPageView(
                        page: book.pages[i],
                        editing: isEditing ? pageEditing(book.pages[i]) : nil,
                        session: isEditing ? hub.session(for: book.pages[i]) : nil
                    )
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(.container, edges: .bottom)

            VStack(spacing: Theme.Spacing.sm) {
                if let term = context.activeTerm {
                    TermCard(term: term) { context.activeTerm = nil }
                        .transition(.opacity)
                }
                if context.recall.isEnabled {
                    RecallBar(pageID: book.pages[safeIndex].id)
                        .transition(.opacity)
                }
                // The keyboard needs the room while the person types into the page.
                if !(isEditing && hub.isTyping) {
                    ReaderControlBar(book: book, index: $index, focus: $focus, showContents: $showContents)
                }
            }
            .animation(Motion.reduced(Motion.quick), value: context.activeTerm)
            .animation(Motion.reduced(Motion.quick), value: context.recall.isEnabled)
        }
        .environment(\.layoutDirection, direction)
        .environment(\.bookPalette, palette)
        .environment(context)
        .dynamicTypeSize(readerTypeSize)
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(focus ? .hidden : .visible, for: .navigationBar)
        .toolbar(focus ? .hidden : .visible, for: .tabBar)
        .statusBarHidden(focus)
        .persistentSystemOverlays(focus ? .hidden : .automatic)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if environment.books.lessonStore != nil {
                    Button {
                        if isEditing { finishEditing() }
                        Motion.animate { isEditing.toggle() }
                    } label: {
                        Image(systemName: isEditing ? "checkmark.circle.fill" : "square.and.pencil")
                    }
                    .accessibilityLabel(isEditing ? "Done Editing" : "Edit")
                    .accessibilityIdentifier("editToggle")
                }
                Button {
                    context.recall.setEnabled(!context.recall.isEnabled)
                } label: {
                    Image(systemName: context.recall.isEnabled ? "magnifyingglass.circle.fill" : "magnifyingglass")
                }
                .accessibilityLabel("Magnifying Glass")
                .accessibilityIdentifier("recallToggle")
                Menu {
                    Picker("Text Size", selection: textSizeBinding) {
                        ForEach(ReaderTextSize.allCases) { size in
                            Text(size.titleKey).tag(size)
                        }
                    }
                } label: {
                    Image(systemName: "textformat.size")
                }
                .accessibilityLabel("Text Size")
                .accessibilityIdentifier("textSizeMenu")
            }
        }
        .sheet(isPresented: $showContents) {
            BookContentsView(book: book, currentIndex: safeIndex) { target in
                Motion.animate { index = target }
            }
            .environment(\.layoutDirection, direction)
            .environment(\.bookPalette, palette)
        }
        .confirmationDialog("Delete this page?", isPresented: $confirmDeletePage, titleVisibility: .visible) {
            Button("Delete Page", role: .destructive) {
                let page = book.pages[safeIndex]
                hub.flushAll()
                apply(page) { LessonEditor.deletePage($0, pageID: page.page.id) }
                hub.reset()
            }
        }
        .alert("The change couldn't be saved.", isPresented: $editFailed) { Button("OK", role: .cancel) {} }
        .onAppear {
            start(book)
            hub.save = { session, final in saveSession(session, final: final) }
        }
        .onDisappear { finishEditing() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { hub.flushAll() }
        }
        .onChange(of: index) { _, newValue in
            hub.flushAll()
            context.activeTerm = nil
            guard book.pages.indices.contains(newValue) else { return }
            environment.books.recordVisit(bookID: book.id, pageID: book.pages[newValue].id)
        }
        .onChange(of: context.recall.level) { _, level in
            environment.books.preferences.recallLevel = level
        }
    }

    // MARK: Editing

    /// Runs an edit on the page's lesson, saves it, and keeps the reader on the same page (or the nearest one when it is gone).
    @discardableResult
    private func apply(_ page: BookPage, _ change: (Lesson) -> Lesson) -> Bool {
        guard environment.books.editLesson(id: page.lessonID, change) else {
            editFailed = true
            return false
        }
        guard let book = environment.books.book(id: bookID) else { return true }
        if let same = book.index(ofPage: page.id) {
            index = same
        } else {
            index = min(max(index, 0), max(book.pages.count - 1, 0))
        }
        return true
    }

    /// Writes every page that was typed into, and forgets the drafts: the pages are read from the store again.
    private func finishEditing() {
        hub.flushAll(final: true)
        hub.reset()
    }

    /// One page of a lesson, written to the store: its blocks, titles and the line under the title.
    private func saveSession(_ session: PageEditSession, final: Bool) -> Bool {
        guard let blocks = session.savedBlocks(final: final) else { return true }
        let saved = environment.books.editLesson(id: session.lessonID) { lesson in
            var result = lesson
            // Only a title this page changed: another page may have renamed the lesson since this draft began.
            if session.lessonTitle != session.originalLessonTitle {
                result = LessonEditor.renameLesson(result, title: session.lessonTitle)
            }
            result = LessonEditor.setPageTitle(result, pageID: session.pageID, title: session.pageTitle)
            result = LessonEditor.setDateLabel(result, pageID: session.pageID, label: session.dateLabel)
            return LessonEditor.replaceBlocks(result, pageID: session.pageID, with: blocks)
        }
        if !saved { editFailed = true }
        return saved
    }

    private func pageEditing(_ page: BookPage) -> PageEditing {
        let pageID = page.page.id
        return PageEditing(
            addPage: {
                hub.flushAll()
                var newID = ""
                let title = String(localized: "New page")
                let saved = apply(page) {
                    let result = LessonEditor.addPage($0, after: pageID, title: title)
                    newID = result.pageID
                    return result.lesson
                }
                hub.reset()
                if saved, let book = environment.books.book(id: bookID),
                   let target = book.index(ofPage: "\(page.lessonID)/\(newID)") {
                    index = target
                }
            },
            movePage: { offset in
                hub.flushAll()
                apply(page) { LessonEditor.movePage($0, pageID: pageID, by: offset) }
                hub.reset()
                // The page moved: follow it.
                if let book = environment.books.book(id: bookID), let target = book.index(ofPage: page.id) { index = target }
            },
            deletePage: { confirmDeletePage = true }
        )
    }

    private func start(_ book: Book) {
        guard !started else { return }
        started = true
        context.recall.setLevel(environment.books.preferences.recallLevel)
        let target = startPageID.flatMap { book.index(ofPage: $0) }
            ?? book.resumeIndex(lastPageID: environment.books.lastPageID(bookID: book.id))
        index = target
        environment.books.recordVisit(bookID: book.id, pageID: book.pages[target].id)
    }

    private var textSizeBinding: Binding<ReaderTextSize> {
        Binding(
            get: { environment.books.preferences.textSize },
            set: { environment.books.preferences.textSize = $0 }
        )
    }

    /// The system text size moved by the person's own step, and one step larger in Focus Mode.
    private var readerTypeSize: DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard let current = all.firstIndex(of: systemTypeSize) else { return systemTypeSize }
        let step = environment.books.preferences.textSize.rawValue + (focus ? 1 : 0)
        let limit = all.firstIndex(of: .accessibility3) ?? (all.count - 1)
        return all[min(max(current + step, 0), limit)]
    }
}
