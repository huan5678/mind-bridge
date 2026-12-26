import AppKit
import MindBridgeCore

// Zones (專區): titled areas that free topics lie in.
extension DocumentState {
    /// Around the selected free topics, or an empty one at `point`, else
    /// in the middle of the window.
    func addZone(at point: LayoutPoint? = nil) {
        guard canAddFreeTopic else { NSSound.beep(); return }
        let free = Set(sheet.freeTopics.map(\.id))
        let ids = point == nil ? selection.filter(free.contains) : []
        let colors = sheet.suggestedBranchColors
        let color = colors[sheet.zones.count % colors.count]
        let size = LayoutSize(width: 320, height: 200)
        let corner = point ?? LayoutPoint(x: (-offset.width) / scale - size.width / 2,
                                          y: (-offset.height) / scale - size.height / 2)
        var zone = Zone(title: "專區 \(sheet.zones.count + 1)", frame: LayoutRect(origin: corner, size: size), topicIds: ids)
        if !ids.isEmpty {
            // Its size is what the layout makes of the topics.
            zone.fitsContent = true
        }
        for (key, value) in ["border-line-color": color, "svg:fill": color + "1F", "border-line-width": "1pt"] {
            setMarkStyle(&zone.rawFields, key, value)
        }
        mutateSheet("新增專區") { sheet in
            for index in sheet.zones.indices { sheet.zones[index].topicIds.removeAll(where: ids.contains) }
            sheet.zones.append(zone)
        }
        select(mark: .zone(zone.id))
        // From here on it has a size of its own, and can be resized.
        if !ids.isEmpty, let frame = layout.zones.first(where: { $0.zoneId == zone.id })?.frame {
            amendSheet { sheet in
                guard let index = sheet.zones.firstIndex(where: { $0.id == zone.id }) else { return }
                sheet.zones[index].frame = frame
                sheet.zones[index].fitsContent = false
            }
        }
    }

    func updateZone(id: String, _ label: String = "編輯專區", _ change: (inout Zone) -> Void) {
        mutateSheet(label) { sheet in
            guard let index = sheet.zones.firstIndex(where: { $0.id == id }) else { return }
            change(&sheet.zones[index])
        }
    }

    func toggleZone(id: String) {
        guard let zone = sheet.zones.first(where: { $0.id == id }) else { return }
        if endPeek(at: id) { return }
        updateZone(id: id, zone.isFolded ? "展開專區" : "收合專區") { $0.isFolded.toggle() }
    }

    /// Keep the shown size when it stops following the contents.
    func setZoneFitsContent(id: String, _ fits: Bool) {
        let shown = layout.zones.first { $0.zoneId == id }?.frame
        updateZone(id: id, "變更專區大小") { zone in
            zone.fitsContent = fits
            if !fits, let shown { zone.frame = shown }
        }
    }

    /// The zone a topic is out of sight in, if any.
    func foldedZone(of topicId: String) -> Zone? {
        sheet.zones.first { zone in
            zone.isFolded && zone.topicIds.contains { sheet.rootTopic.find(id: $0)?.find(id: topicId) != nil }
        }
    }
}
