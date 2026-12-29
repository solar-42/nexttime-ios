import MapKit
import SwiftUI
import NextTimeReleaseCore

struct FootprintsView: View {
    @Environment(\.journalPalette) private var palette
    let store: Store
    @State private var showingMap = false
    @State private var selected: VenuePin?
    var body: some View {
        let summary = store.journal.footprints
        let offline = summary.offline, groups = summary.cities
        let pins = venuePins(offline)
        let missingCount = offline.count - pins.reduce(0) { $0 + $1.events.count }
        GeometryReader { geometry in
            List {
                JournalListHeader(page: .footprints, image: store.banners[.footprints], actions: headerActions)

                if showingMap {
                    JournalMap(pins: pins.map(\.mapPin), missingCount: missingCount,
                               didSelect: { id in selected = pins.first { $0.id == id } }, returnToList: { showingMap = false })
                        .frame(height: max(360, geometry.size.height))
                        .journalCardRow()
                } else {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            JournalAdaptiveRow { totals(summary) }
                            Divider()
                            Text("线上看过 \(store.journal.onlineCount) 场，不计入线下足迹。")
                                .font(.footnote).foregroundStyle(JournalPalette.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .journalCard()
                    }.journalCardRow()
                    if offline.isEmpty {
                        Section {
                            JournalEmptyCard(title: "现场足迹会出现在这里", message: "在演出详情标记「线下看过」，即可加入足迹。", icon: "mappin") {}
                        }.journalCardRow()
                    }
                    if missingCount > 0 {
                        Text("\(missingCount) 场暂无可用的场馆坐标，仍可在列表查看。")
                            .font(.footnote).foregroundStyle(JournalPalette.muted)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                    }
                    ForEach(groups.keys.sorted(), id: \.self) { city in
                        let events = groups[city] ?? []
                        Section("\(city) · \(events.count) 场") {
                            ForEach(events) { event in
                                NavigationLink { EventView(store: store, eventID: event.id) } label: {
                                    JournalEventRow(fields: event.fields, decoration: .venue)
                                }.journalRow()
                                if let address = event.fields.address.nonEmpty {
                                    Text(address).font(.footnote).foregroundStyle(JournalPalette.muted).textSelection(.enabled).journalRow()
                                }
                                if let map = mapURL(event) {
                                    Link("在高德查看场馆", destination: map).font(.footnote).journalRow()
                                }
                            }
                        }
                    }
                }
            }.journalBrowseList()
        }
        .journalTabTitle("足迹", subtitle: BannerPage.footprints.subtitle, banner: store.banners[.footprints]) { headerActions }
        .sheet(item: $selected) { pin in
            NavigationStack {
                List {
                    ForEach(pin.events) { event in
                        NavigationLink { EventView(store: store, eventID: event.id) } label: {
                            JournalEventRow(fields: event.fields, decoration: .venue)
                        }.journalRow()
                    }
                }
                .journalList()
                .navigationTitle(pin.name).navigationBarTitleDisplayMode(.inline)
            }.presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private var headerActions: some View {
        Button { showingMap.toggle() } label: {
            Label(showingMap ? "列表" : "地图", systemImage: showingMap ? "list.bullet" : "map")
        }
    }

    @ViewBuilder private func totals(_ summary: Footprints) -> some View {
        total("线下场次", count: summary.offline.count, unit: "场")
        total("到访城市", count: summary.cityCount, unit: "座")
        total("陪伴年份", count: summary.yearCount, unit: "年")
    }

    private func total(_ label: String, count: Int, unit: String) -> some View {
        VStack(spacing: 4) {
            Text("\(count)").font(.system(.largeTitle, design: .serif, weight: .semibold)).monospacedDigit().foregroundStyle(palette.accent)
            Text(label).font(.subheadline).foregroundStyle(JournalPalette.muted)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)，\(count) \(unit)")
    }

    private func venuePins(_ offline: [Event]) -> [VenuePin] {
        var pins: [String: VenuePin] = [:]
        for event in offline {
            let source = event.catalogReference?.record["data"] as? JSONObject ??
                event.receivedEvent.flatMap { try? NextTimeArchive.object($0)["fields"] as? JSONObject }
            guard let source, let location = source["location"] as? JSONObject,
                  let raw = location["coordinates"] as? JSONObject, let coordinate = VenueCoordinate(raw) else { continue }
            let original = Fields(publicData: source)
            guard original.city == event.fields.city, original.venue == event.fields.venue, original.address == event.fields.address else { continue }
            let point = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let key = "\(original.venue)/\(String(format: "%.4f", coordinate.latitude))/\(String(format: "%.4f", coordinate.longitude))"
            if var existing = pins[key] { existing.events.append(event); pins[key] = existing }
            else { pins[key] = VenuePin(id: key, name: original.venue.nonEmpty ?? "场馆", point: point, events: [event]) }
        }
        return pins.values.sorted { $0.id < $1.id }
    }
}

private struct VenuePin: Identifiable {
    let id: String, name: String, point: CLLocationCoordinate2D
    var events: [Event]
    var mapPin: JournalMapPin {
        JournalMapPin(id: id, name: name, latitude: point.latitude, longitude: point.longitude, count: events.count)
    }
}
