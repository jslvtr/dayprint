import PhotosUI
import SwiftUI

struct JournalView: View {
    private enum Tab { case journal, history }

    @Environment(\.scenePhase) private var scenePhase
    @State private var model = JournalModel()
    @State private var tab = Tab.journal
    @State private var day = JournalDay.today
    @State private var pagerPosition = ScrollPosition()
    @State private var followsToday = true
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickingDate = false
    @State private var draftDate = Date.now
    @State private var removingPhoto = false
    @State private var selecting = false
    @State private var selected: Set<JournalDay> = []
    @State private var detail: JournalEntry?
    @State private var printSelection: PrintSelection?
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 65.0

    private var entry: JournalEntry? { model.entries.first { $0.day == day } }
    private let printStore = PrintStore.configured

    var body: some View {
        VStack(spacing: 0) {
            masthead
            ScrollView {
                Group {
                    switch tab {
                    case .journal: journal
                    case .history: history
                    }
                }
                .frame(maxWidth: 660)
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.top)
            .id(tab)
            if tab == .history && selecting { selectionBar }
            tabs
        }
        .background(Paper.background.ignoresSafeArea())
        .foregroundStyle(Paper.ink)
        .tint(Paper.red)
        .task { await model.load() }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            let destination = day
            pickerItem = nil
            Task { await model.importPhoto(item, on: destination) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshToday() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            refreshToday()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refreshToday()
        }
        .sheet(isPresented: $pickingDate) { dateSheet }
        .sheet(item: $detail) { entry in detailSheet(entry) }
        .sheet(item: $model.share) { batch in ShareSheet(files: batch.files) }
        .sheet(item: $printSelection) { selection in
            if let printStore {
                PrintOrderView(entries: selection.entries, store: printStore)
            }
        }
        .confirmationDialog("Remove this print?", isPresented: $removingPhoto, titleVisibility: .visible) {
            if let entry {
                Button("Remove photo", role: .destructive) { Task { await model.remove(entry) } }
            }
        } message: {
            Text("This removes the journal copy for this day.")
        }
        .alert("Dayprint", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var masthead: some View {
        HStack(spacing: 8) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Paper.red)
                .accessibilityHidden(true)
            Text("DAYPRINT")
                .font(Paper.stamp)
                .tracking(3)
                .accessibilityLabel("Dayprint")
            Spacer()
            if model.loading || model.working {
                ProgressView().accessibilityLabel(model.loading ? "Loading journal" : "Working")
            }
        }
        .frame(maxWidth: 660)
        .padding(.horizontal, 24)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { rule }
    }

    private var journal: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Text(day == .today ? "Today" : day.date.formatted(.dateTime.weekday(.wide)))
                    .font(Paper.heading(titleSize))
                    .lineLimit(1)
                    .minimumScaleFactor(0.48)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button {
                    draftDate = day.date
                    pickingDate = true
                } label: {
                    Image(systemName: "calendar")
                        .font(.title3.weight(.semibold))
                        .frame(width: 48, height: 48)
                        .background(Paper.card, in: Circle())
                        .overlay(Circle().strokeBorder(Paper.ink, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.top, 5)
                .accessibilityLabel("Choose date")
            }

            if model.loading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                dayPager
                if entry != nil {
                    HStack(alignment: .center, spacing: 12) {
                        photoPicker {
                            actionLabel("Replace photo", icon: "arrow.trianglehead.clockwise")
                        }
                        Menu {
                            Button("Remove photo", systemImage: "trash", role: .destructive) {
                                removingPhoto = true
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.title3.weight(.bold))
                                .frame(width: 50, height: 50)
                                .background(Paper.card, in: Circle())
                                .overlay(Circle().strokeBorder(Paper.ink, lineWidth: 1))
                        }
                        .tint(Paper.ink)
                        .disabled(model.working)
                        .accessibilityLabel("Photo actions")
                    }
                } else {
                    photoPicker {
                        actionLabel("Add photo", icon: "plus")
                    }
                }
            }

            if !followsToday {
                Button {
                    open(.today)
                } label: {
                    Label("Back to today", systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
        }
    }

    private var dayPager: some View {
        // Keep adjacent prints loaded and preserve their identities as the window moves.
        let days = (-1...1).compactMap { offset in
            JournalDay.calendar.date(byAdding: .day, value: offset, to: day.date).map(JournalDay.init)
        }
        return ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(days) { date in
                    dayPrint(date)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                        .containerRelativeFrame(.horizontal)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .defaultScrollAnchor(.center)
        .scrollPosition($pagerPosition)
        .onScrollPhaseChange { _, phase, context in
            guard phase == .idle else { return }
            let geometry = context.geometry
            let width = geometry.containerSize.width
            guard width > 0 else { return }
            let page = Int((geometry.contentOffset.x / width).rounded())
            guard days.indices.contains(page), days[page] != day else { return }

            // The selected print becomes the middle page in the same update.
            open(days[page])
            pagerPosition.scrollTo(x: width)
        }
        .padding(.horizontal, -24)
        .padding(.vertical, -16)
    }

    @ViewBuilder
    private func dayPrint(_ date: JournalDay) -> some View {
        if let entry = model.entries.first(where: { $0.day == date }) {
            Button { detail = entry } label: {
                printFrame(day: entry.day) {
                    PhotoPreview(entry: entry, maxPixelSize: 1400)
                }
                .contentShape(Rectangle())
                .modifier(PrintTilt())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View photo")
        } else {
            photoPicker {
                printFrame(day: date) {
                    ZStack {
                        Paper.olive
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(Paper.moss.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                            .padding(13)
                        VStack(spacing: 12) {
                            Image(systemName: "photo")
                                .font(.system(size: 38, weight: .light))
                                .accessibilityHidden(true)
                            Text("No photo yet")
                                .font(.system(.title2, design: .serif, weight: .bold))
                        }
                        .foregroundStyle(Paper.moss)
                    }
                }
                .contentShape(Rectangle())
                .rotationEffect(.degrees(-1.5))
            }
            .padding(.horizontal, 4)
            .accessibilityLabel("No photo yet. Add photo")
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("History")
                    .font(Paper.heading(titleSize))
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !model.entries.isEmpty {
                    Button(selecting ? "Done" : "Select") {
                        selecting.toggle()
                        selected.removeAll()
                    }
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Paper.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Paper.ink, lineWidth: 1))
                    .buttonStyle(.plain)
                    .disabled(model.working)
                }
            }

            if model.loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 180)
            } else if model.entries.isEmpty {
                ContentUnavailableView("No prints yet", systemImage: "photo.on.rectangle",
                                       description: Text("Days with a saved photo will appear here."))
                    .frame(minHeight: 200)
                Button {
                    open(.today)
                } label: {
                    actionLabel("Go to today", icon: "arrow.right")
                }
                .buttonStyle(.plain)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 142), spacing: 13, alignment: .top)], spacing: 15) {
                    ForEach(model.entries) { entry in
                        historyCard(entry)
                    }
                }
            }
        }
    }

    private func historyCard(_ entry: JournalEntry) -> some View {
        let isSelected = selected.contains(entry.day)
        return Button {
            if selecting {
                if isSelected { selected.remove(entry.day) }
                else { selected.insert(entry.day) }
            } else {
                detail = entry
            }
        } label: {
            printFrame(day: entry.day, compact: true) {
                PhotoPreview(entry: entry, maxPixelSize: 600)
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Paper.ink)
                        .padding(5)
                        .background(isSelected ? Paper.yellow : Paper.card, in: Circle())
                        .padding(13)
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(Paper.red, lineWidth: 3)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.day.date.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var tabs: some View {
        HStack(spacing: 8) {
            tabButton(.journal, title: "Journal", icon: "book.closed")
            tabButton(.history, title: "History", icon: "rectangle.on.rectangle")
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 9)
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity)
        .background(Paper.background)
        .overlay(alignment: .top) { rule }
    }

    private func tabButton(_ destination: Tab, title: String, icon: String) -> some View {
        Button {
            tab = destination
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(tab == destination ? Paper.card : Paper.ink)
                .background(tab == destination ? Paper.ink : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == destination ? .isSelected : [])
    }

    private var selectionBar: some View {
        VStack(spacing: 8) {
            Text("\(selected.count) selected")
                .font(Paper.stamp)
            if printStore != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        printButton.fixedSize(horizontal: true, vertical: false)
                        shareButton.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(spacing: 8) {
                        printButton
                        shareButton
                    }
                }
            } else {
                shareButton
            }
        }
        .disabled(selected.isEmpty || model.working)
        .opacity(selected.isEmpty || model.working ? 0.55 : 1)
        .frame(maxWidth: 500)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) { rule }
    }

    private var printButton: some View {
        Button {
            printSelection = PrintSelection(entries: model.entries.filter { selected.contains($0.day) })
        } label: {
            actionLabel("Order prints", icon: "printer")
        }
        .buttonStyle(.plain)
    }

    private var shareButton: some View {
        Button {
            Task { await model.export(selected) }
        } label: {
            actionLabel("Share JPEGs", icon: "square.and.arrow.up", background: printStore == nil ? Paper.yellow : Paper.card)
        }
        .buttonStyle(.plain)
    }

    private var rule: some View {
        Rectangle().fill(Paper.ink.opacity(0.21)).frame(height: 1)
            .accessibilityHidden(true)
    }

    private var dateSheet: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Journal date", selection: $draftDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.calendar, JournalDay.calendar)
                    .padding(16)
                    .frame(maxWidth: 450)
                    .frame(maxWidth: .infinity)
            }
            .background(Paper.background)
            .navigationTitle("Choose a day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { pickingDate = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        open(JournalDay(draftDate))
                        pickingDate = false
                    }
                    .bold()
                }
            }
        }
    }

    private func detailSheet(_ entry: JournalEntry) -> some View {
        NavigationStack {
            ScrollView {
                printFrame(day: entry.day, ratio: 0.84) {
                    PhotoPreview(entry: entry, maxPixelSize: 2200, fills: false)
                }
                .frame(maxWidth: 550)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(Paper.background)
            .navigationTitle(entry.day.date.formatted(date: .abbreviated, time: .omitted))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { detail = nil }
                }
                if tab == .history {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Edit day") {
                            open(entry.day)
                            detail = nil
                        }
                    }
                }
            }
        }
    }

    nonisolated private func printFrame<Contents: View>(
        day: JournalDay, compact: Bool = false, ratio: CGFloat = 1,
        @ViewBuilder contents: () -> Contents
    ) -> some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 13) {
            Color.clear
                .aspectRatio(ratio, contentMode: .fit)
                .overlay { contents() }
                .clipped()
            Text(day.date.formatted(compact ? .dateTime.day().month(.abbreviated).year() :
                .dateTime.weekday(.wide).day().month(.abbreviated).year()))
                .font(compact ? Paper.stamp : .system(.headline, design: .monospaced))
                .multilineTextAlignment(.leading)
                .padding(.bottom, compact ? 3 : 7)
        }
        .padding(compact ? 8 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Paper.card, in: RoundedRectangle(cornerRadius: 3))
        .overlay {
            RoundedRectangle(cornerRadius: 3).strokeBorder(Paper.ink.opacity(0.16), lineWidth: 1)
        }
        .shadow(color: Paper.ink.opacity(0.13), radius: 6, x: 1, y: 3)
    }

    private func photoPicker<PickerLabel: View>(
        @ViewBuilder label: @Sendable () -> PickerLabel
    ) -> some View {
        PhotosPicker(selection: $pickerItem, matching: .images, preferredItemEncoding: .current, label: label)
        .buttonStyle(.plain)
        .disabled(model.working)
        .opacity(model.working ? 0.55 : 1)
    }

    nonisolated private func actionLabel(_ title: String, icon: String, background: Color = Paper.yellow) -> some View {
        Label(title, systemImage: icon)
            .font(.system(.headline, design: .rounded, weight: .bold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(Paper.ink, lineWidth: 1))
            .foregroundStyle(Paper.ink)
    }

    private func open(_ destination: JournalDay) {
        day = destination
        followsToday = destination == .today
        tab = .journal
    }

    private func refreshToday() {
        if followsToday { day = .today }
    }
}

private struct PrintTilt: ViewModifier {
    // Keep the same tilt as the page scrolls into view and becomes centered.
    @State private var degrees = Double.random(in: -2.5...2.5)

    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(degrees))
    }
}
