import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NextTimeReleaseCore

final class IntakeTests: XCTestCase, @unchecked Sendable {
    let url = "https://www.bilibili.com/video/BV1234567890"
    func catalog(_ name: String = "shows", url: String? = nil) throws -> Catalog {
        let data: JSONObject = ["title":"一场演出", "time":["date":"2026-11-08"], "links":[["url":url ?? self.url]]]
        let record: JSONObject = ["kind":"event", "id":"one", "revision":1, "data":data]
        return Catalog(dataset:name, digest:name, raw:try JSONSerialization.data(withJSONObject:["records":[record]]))
    }

    @MainActor func testPasteReadsUTF8RepresentationAsTextRatherThanTemporaryURL() async throws {
        let text = "【【现场】星光音乐会《约定》【返场】｜完整版 🎸】-哔哩哔哩 https://b23.tv/NTQApaste110?from=test"
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { completion in
            completion(Data(text.utf8), nil); return nil
        }
        let result = await Intake.pasteText(from: provider)
        XCTAssertEqual(result, text)
        let link = try XCTUnwrap(result.flatMap(Intake.shared))
        XCTAssertEqual(link.title, "【现场】星光音乐会《约定》【返场】｜完整版 🎸")
        XCTAssertEqual(link.url, "https://b23.tv/NTQApaste110")
    }

    @MainActor func testPasteAcceptsAWebURLButNotAFileURL() async throws {
        let web = try XCTUnwrap(URL(string: url))
        let result = await Intake.pasteText(from: NSItemProvider(object: web as NSURL))
        XCTAssertEqual(result, url)
        let file = URL(fileURLWithPath: "/tmp/not-a-video-link.txt")
        let other = await Intake.pasteText(from: NSItemProvider(object: file as NSURL))
        XCTAssertNil(other)
    }

    func testFootprintsUseOnlyExplicitDistinctAttendance() throws {
        let refs = MatchIndex(try [catalog(), catalog("another")]).shows
        var journal = Journal()
        journal.toggleFavorite(refs[0])
        var event = Event(); event.catalogReference = refs[0]; event.fields = refs[0].fields
        event.fields.city = "厦门"; event.flags.wish = true; journal.put(event)
        XCTAssertEqual(journal.footprints.offline.count, 0)
        event.flags.online = true; journal.put(event)
        XCTAssertEqual(journal.onlineCount, 1); XCTAssertEqual(journal.footprints.yearCount, 0)
        event.flags.offline = true; journal.put(event)
        event.id = newID(); journal.put(event)
        XCTAssertEqual(journal.offlineCount, 1); XCTAssertEqual(journal.onlineCount, 1)
        event.id = newID(); event.catalogReference = refs[1]; event.fields.city = " 厦门 "
        event.fields.date = "2026-12-01"; journal.put(event)
        var unknown = Event(); unknown.flags.offline = true; unknown.fields.city = "线上"; journal.put(unknown)
        let summary = journal.footprints
        XCTAssertEqual(summary.offline.count, 3); XCTAssertEqual(summary.offline.first?.id, event.id)
        XCTAssertEqual(summary.cities["厦门"]?.count, 2); XCTAssertEqual(summary.cityCount, 1)
        XCTAssertEqual(summary.yearCount, 1); XCTAssertEqual(summary.cities["未记录城市"]?.count, 1)
    }

    func testDirectPhotoImportDeduplicatesWithinEventButAllowsExplicitReuse() {
        var journal = Journal(); var event = Event(); let second = Event()
        journal.put(event); journal.put(second)
        var asset = Asset(name: "photo", mime: "image/jpeg", digest: "a", bytes: 1, width: nil, height: nil, durationMS: nil)
        asset.sourceDigest = "original"
        XCTAssertTrue(journal.addMedia(asset, to: event.id))
        event = journal.loadEvent(event.id)!
        var fragment = Fragment(); fragment.media = event.pending; event.pending = []; event.fragments = [fragment]
        journal.put(event)
        asset.id = newID(); asset.digest = "b"
        XCTAssertFalse(journal.addMedia(asset, to: event.id))
        XCTAssertEqual(journal.loadEvent(event.id), event)
        XCTAssertTrue(journal.addMedia(asset, to: second.id))
        XCTAssertEqual(journal.assets.count, 1)
        XCTAssertEqual(journal.loadEvent(second.id)?.pending.first?.assetID, fragment.media.first?.assetID)
    }

    func testDirectImportOfPendingItemUsesSameAttachmentAndCanUndo() throws {
        var journal = Journal(); let event = Event(); journal.put(event)
        let asset = Asset(name: "photo", mime: "image/jpeg", digest: "a", bytes: 1, width: nil, height: nil, durationMS: nil)
        XCTAssertTrue(journal.receiveMedia(Intake(title: "photo"), asset: asset))
        let original = journal.library.inbox
        XCTAssertTrue(journal.addMedia(asset, to: event.id))
        XCTAssertTrue(journal.library.inbox.isEmpty)
        XCTAssertFalse(journal.attach(original, event: event))
        XCTAssertEqual(journal.loadEvent(event.id)?.pending.count, 1)
        try journal.undoAttachments()
        XCTAssertEqual(journal.loadEvent(event.id), event)
        XCTAssertEqual(journal.library.inbox, original)
    }

    func testOnlyOneCompleteVideoAndMinimalShareFields() throws {
        let text = "【演出记录】 分享到这里 \(url)/?share_source=secret&p=2。"
        let item = try XCTUnwrap(Intake.shared(text))
        XCTAssertEqual(item.title, "演出记录"); XCTAssertEqual(item.url, url + "?p=2")
        XCTAssertEqual(VideoLink.parse("【\(url)?tracking=secret】")?.title, "B 站视频")
        XCTAssertEqual(VideoLink.shared(["【演出记录】", url])?.title, "演出记录")
        XCTAssertNil(VideoLink.shared([url, url + " https://b23.tv/abc"]))
        XCTAssertEqual(MatchIndex.catalogLink(url + url)?.url, url)
        XCTAssertNil(MatchIndex.catalogLink(url + "https://b23.tv/abc"))
        for invalid in [url + url, url + "X", url + "_bad", url + "/more", url + "?p=0", url + "?p=2&p=1", "https://fake.com/" + url, "https://b23.tv.evil/abc", url + " https://b23.tv/abc"] {
            XCTAssertNil(Intake.shared(invalid), invalid)
        }
    }

    func testCompleteBilibiliShareTitles() throws {
        let title = "【现场】星光音乐会《约定》【返场】｜完整版 🎸"
        let share = "【\(title)】-哔哩哔哩\n\(url)?share_source=secret"
        XCTAssertEqual(Intake.shared(share)?.title, title)
        XCTAssertEqual(VideoLink.shared([url], titles: [title])?.title, title)
        XCTAssertEqual(VideoLink.shared([url], titles: [url + "?private=1"])?.title, "B 站视频")
        XCTAssertEqual(VideoLink.shared(["【现场】", share, url])?.title, title)
        XCTAssertEqual(VideoLink.shared(["【\(title)】", url])?.title, title)
        XCTAssertEqual(VideoLink.parse("【现场】【返场】《约定》 \(url)")?.title, "【现场】【返场】《约定》")
        XCTAssertEqual(VideoLink.parse("【现场】星光音乐会-哔哩哔哩 \(url)")?.title, "【现场】星光音乐会")
        XCTAssertEqual(VideoLink.parse("【现场】 星光音乐会 - 哔哩哔哩 \(url)")?.title, "【现场】 星光音乐会")
        XCTAssertEqual(VideoLink.parse("星光音乐会 - 哔哩哔哩 \(url)")?.title, "星光音乐会")
        XCTAssertEqual(VideoLink.parse("私人备注\n\(url)?tracking=【不要保存】")?.title, "B 站视频")
        XCTAssertEqual(VideoLink.parse("【\(String(repeating: "长", count: 181))】 \(url)")?.title, "B 站视频")
    }

    func testReshareRepairsOnlyTruncatedInboxTitle() throws {
        let index = MatchIndex([])
        var journal = Journal()
        let original = Intake(title: "【现场", url: url)
        XCTAssertTrue(journal.receive(original, index: index))
        let full = try XCTUnwrap(Intake.shared("【【现场】星光音乐会】-哔哩哔哩 \(url)"))
        XCTAssertFalse(journal.receive(full, index: index))
        var expected = original; expected.title = "【现场】星光音乐会"
        XCTAssertEqual(journal.library.inbox, [expected])
        XCTAssertFalse(journal.receive(Intake(title: "其他不相关的标题", url: url), index: index))
        XCTAssertFalse(journal.receive(try XCTUnwrap(Intake.shared(url)), index: index))
        XCTAssertEqual(journal.library.inbox, [expected])
        XCTAssertTrue(journal.attach([expected], to: MatchIndex(try [catalog()]).shows[0]))
        journal.events[0].fragments[0].title = "我的标题"
        XCTAssertFalse(journal.receive(full, index: index))
        XCTAssertEqual(journal.events[0].fragments.map(\.title), ["我的标题"])
    }

    func testShortOrAmbiguousLinkNeverCreatesAttendance() throws {
        let short = "https://b23.tv/n123"
        var journal = Journal()
        let index = MatchIndex(try [catalog(), catalog("two"), catalog("three", url: short)])
        for text in [short, url, url + "?p=1"] {
            journal.receive(try XCTUnwrap(Intake.shared(text)), index:index)
        }
        XCTAssertEqual(journal.library.inbox.count, 2)
        XCTAssertTrue(journal.events.isEmpty)
        XCTAssertEqual(journal.offlineCount, 0)
    }

    func testAttachUndoDoesNotDuplicatePrivateNotesAndProtectsEdits() throws {
        let index = MatchIndex(try [catalog()]); var journal = Journal()
        var event = Event(); event.note = "旧笔记"; event.catalogReference = index.shows[0]
        journal.put(event)
        let link = try XCTUnwrap(Intake.shared(url)); journal.receive(link, index:index); journal.receive(link, index:index)
        XCTAssertEqual(journal.events.first?.fragments.count, 1)
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(journal.library.undo), as:UTF8.self).contains(event.note))
        var edited = journal; edited.events[0].note = "不能撤销此编辑"
        XCTAssertThrowsError(try edited.undoAttachments()); XCTAssertEqual(edited.events.first?.note, "不能撤销此编辑")
        journal = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(journal))
        try journal.undoAttachments(); XCTAssertEqual(journal.events, [event]); XCTAssertEqual(journal.library.inbox,[link])
    }

    func testFiftyItemsAcrossDatesAndMultipleShowsUndoAtomically() throws {
        var journal = Journal(); let index = MatchIndex(try [catalog(), catalog("guest")])
        for n in 0..<50 {
            let id = String(n)
            let asset = Asset(name:id, mime:n % 2 == 0 ? "image/jpeg" : "video/mp4", digest:id, bytes:1, width:nil, height:nil, durationMS:nil)
            let item = Intake(batch:"batch", date:["2026-11-08", "2026-11-09", ""][n % 3], title:id)
            journal.receiveMedia(item, asset:asset); journal.receiveMedia(item, asset:asset)
        }
        let pending = journal.library.inbox
        XCTAssertEqual(pending.count,50); XCTAssertEqual(journal.assets.count,50); XCTAssertTrue(journal.events.isEmpty)
        journal.attach(Array(pending.prefix(20)), to:index.shows[0]); journal.attach(Array(pending.dropFirst(20)), to:index.shows[1])
        XCTAssertEqual(journal.events.count,2); XCTAssertEqual(journal.offlineCount,0)
        var edited = journal; edited.events[0].flags.offline = true
        XCTAssertThrowsError(try edited.undoAttachments()); XCTAssertEqual(edited.events.count,2); XCTAssertTrue(edited.library.inbox.isEmpty)
        try journal.undoAttachments(); XCTAssertTrue(journal.events.isEmpty)
        XCTAssertEqual(Set(journal.library.inbox.map(\.id)),Set(pending.map(\.id)))
    }

    func testSharedQueueRetainsUntilAcknowledgedAndClearsOnReset() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(newID())
        defer { try? FileManager.default.removeItem(at:folder) }
        let queue = ShareInbox(container:folder)
        try queue.save(try XCTUnwrap(VideoLink.parse("【现场】" + url + "?tracking=secret")))
        let pending = try queue.pending(); XCTAssertEqual(pending.first?.link.url,url)
        XCTAssertEqual(try queue.pending().count,1)
        try queue.acknowledge(try XCTUnwrap(pending.first)); XCTAssertTrue(try queue.pending().isEmpty)
        try queue.save(try XCTUnwrap(VideoLink.parse(url))); try queue.reset(); XCTAssertTrue(try queue.pending().isEmpty)
    }
}

extension IntakeTests {
    func testEditedOrDeletedEventReleasesUndoAndCannotBeRevivedByStaleSelection() throws {
        let index = MatchIndex(try [catalog()])
        let item = try XCTUnwrap(Intake.shared(url))
        var journal = Journal()
        journal.receive(item, index: index)
        var event = try XCTUnwrap(journal.events.first)
        var edited = journal
        event.note = "编辑后保留"
        edited.put(event)
        XCTAssertNil(edited.lastLinkedID)
        journal.remove(try XCTUnwrap(journal.events.first))
        XCTAssertTrue(journal.library.undo.isEmpty)
        journal.receive(item, index: MatchIndex([]))
        XCTAssertFalse(journal.attach([item], event: event))
        XCTAssertFalse(journal.attach([item, Intake(title: "过期")], to: index.shows[0]))
        XCTAssertTrue(journal.events.isEmpty)
        XCTAssertEqual(journal.library.inbox, [item])
    }

    func testMediaLibraryOnlyShowsLiveUsesAndPreventsDuplicateRestores() throws {
        var journal = Journal()
        let index = MatchIndex(try [catalog()])
        let photo = Asset(name: "001", mime: "image/jpeg", digest: "a", bytes: 1, width: nil, height: nil, durationMS: nil)
        var movie = Asset(name: "002", mime: "video/mp4", digest: "b", bytes: 2, width: nil, height: nil, durationMS: 3)
        movie.sourceDigest = "original"
        let first = Intake(batch: "batch", title: photo.name), second = Intake(batch: "batch", title: movie.name)
        journal.receiveMedia(first, asset: photo); journal.receiveMedia(second, asset: movie)
        let batch = journal.library.inbox
        XCTAssertTrue(journal.attach([batch[0]], to: index.shows[0]))
        XCTAssertTrue(journal.attach([batch[1]], to: index.shows[0]))
        XCTAssertEqual(journal.mediaGroups(.photo).first?.assets, [photo])
        XCTAssertEqual(journal.mediaGroups(.video).first?.assets, [movie])
        XCTAssertTrue(journal.mediaGroups(.unassigned).isEmpty)
        try journal.undoAttachments()
        XCTAssertEqual(journal.mediaGroups(.unassigned).first?.assets, [photo, movie])
        journal.dismissIntake(second.id)
        XCTAssertTrue(journal.mediaGroups(.video).isEmpty)
        var alternate = movie; alternate.id = newID(); alternate.digest = "reencoded"
        XCTAssertTrue(journal.receiveMedia(Intake(title: "另一份"), asset: alternate))
        XCTAssertFalse(journal.restore(try XCTUnwrap(journal.deleted.first)))
        XCTAssertEqual(journal.mediaGroups(.video).first?.assets, [movie])
        journal.assets.insert(alternate, at: 0)
        XCTAssertFalse(journal.receiveMedia(Intake(title: "同视频"), asset: alternate))
        journal.dismissIntake(first.id)
        XCTAssertTrue(journal.restore(try XCTUnwrap(journal.deleted.last)))
        XCTAssertEqual(journal.mediaGroups(.photo).first?.assets, [photo])
    }

    func testIgnoredLinkCannotBeRestoredTwiceAfterReimport() throws {
        let link = try XCTUnwrap(Intake.shared(url)); var journal = Journal()
        journal.receive(link, index: MatchIndex([])); journal.dismissIntake(link.id)
        journal.receive(try XCTUnwrap(Intake.shared(url)), index: MatchIndex(try [catalog()]))
        XCTAssertFalse(journal.restore(try XCTUnwrap(journal.deleted.first)))
        XCTAssertTrue(journal.library.inbox.isEmpty)
    }
}

extension IntakeTests {
    func testCaptureDayUsesOriginalCameraDayNotFileTimestamp() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(newID())
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        for stamp in ["2026:11:08 00:02:01", ""] {
            let file = dir.appendingPathComponent(newID() + ".jpg")
            let output = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            let properties = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: stamp]]
            CGImageDestinationAddImage(output, image, stamp.isEmpty ? nil : properties as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(output))
            let day = await MediaProcessor.captureDay(file, video: false)
            XCTAssertEqual(day, stamp.isEmpty ? "" : "2026-11-08")
            let copy = dir.appendingPathComponent(newID() + ".jpg")
            _ = try MediaProcessor.photo(source: file, output: copy)
            let copyDay = await MediaProcessor.captureDay(copy, video: false)
            XCTAssertEqual(copyDay, "")
        }
    }
}

extension IntakeTests {
    func testLocalPhotoAndVideoCovers() async throws {
        guard let folder = ProcessInfo.processInfo.environment["NEXTTIME_MIXED_MEDIA"] else {
            throw XCTSkip("Run Tools/make-intake-fixtures.zsh first")
        }
        for video in [false, true] {
            let file = URL(fileURLWithPath: folder).appendingPathComponent(video ? "1.mov" : "1.jpg")
            let image = await MediaProcessor.thumbnail(file, video: video, maxPixels: 40)
            let cover = try XCTUnwrap(image)
            XCTAssertLessThanOrEqual(max(cover.width, cover.height), 40)
            let missing = await MediaProcessor.thumbnail(file.appendingPathExtension("missing"), video: video)
            XCTAssertNil(missing)
        }
    }

    func testMixedFilesThroughMediaProcessorAndUndo() async throws {
        guard let folder = ProcessInfo.processInfo.environment["NEXTTIME_MIXED_MEDIA"] else {
            throw XCTSkip("Set NEXTTIME_MIXED_MEDIA to the output of Tools/make-intake-fixtures.zsh")
        }
        let files = FileManager.default
        let temp = files.temporaryDirectory.appendingPathComponent(newID())
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temp) }
        var journal = Journal()
        let index = MatchIndex(try [catalog()])
        var outputs = [String: URL]()
        for n in 1...25 {
            for video in [false, true] {
                let name = "\(n)." + (video ? "mov" : "jpg")
                let job = MediaJob(name: name, isVideo: video, eventID: "")
                // Exercise both an upgraded job with no suffix and newly staged movies.
                let staged = n == 1 ? temp.appendingPathComponent(job.id) : job.stagedSource(in: temp)
                try files.copyItem(at: URL(fileURLWithPath: folder).appendingPathComponent(name), to: staged)
                let source = try job.prepareSource(in: temp)
                XCTAssertEqual(try job.prepareSource(in: temp), source)
                let output = temp.appendingPathComponent(newID() + (video ? ".mp4" : ".jpg"))
                let asset = try await MediaProcessor.process(job, source: source, output: output)
                outputs[asset.digest] = output
                XCTAssertGreaterThan(asset.bytes, 0); XCTAssertEqual(asset.digest, try MediaProcessor.digest(output))
                XCTAssertEqual(asset.isVideo, video); XCTAssertEqual(asset.durationMS != nil, video)
                let day = await MediaProcessor.captureDay(source, video: video)
                XCTAssertEqual(day, video ? "2026-11-08" : "")
                let item = Intake(batch: "mixed", date: day, title: name)
                XCTAssertTrue(journal.receiveMedia(item, asset: asset))
                XCTAssertFalse(journal.receiveMedia(Intake(title: name), asset: asset))
            }
        }
        journal = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(journal))
        XCTAssertEqual(journal.mediaGroups(.unassigned).first?.assets.count, 50)
        XCTAssertTrue(journal.attach(journal.library.inbox, to: index.shows[0]))
        XCTAssertEqual(journal.mediaGroups(.photo).first?.assets.count, 25)
        XCTAssertEqual(journal.mediaGroups(.video).first?.assets.count, 25)
        XCTAssertEqual(journal.offlineCount, 0)
        let backup = try journal.libraryPackage(selection: .all)
        XCTAssertEqual(backup.mediaCount, 50)
        let file = temp.appendingPathComponent("mixed.nexttime")
        try backup.write(to: file) { try XCTUnwrap(outputs[$0]) }
        let archive = try NextTimeArchive.read(file, staging: temp.appendingPathComponent("unpacked"))
        let content = try XCTUnwrap(archive.manifest["content"] as? JSONObject)
        var restored = Journal()
        let result = try restored.importLibrary(XCTUnwrap(content["private"] as? JSONObject), mode: .restore)
        XCTAssertEqual(result.restored, 1)
        XCTAssertEqual(restored.mediaGroups(.photo).first?.assets.count, 25)
        XCTAssertEqual(restored.mediaGroups(.video).first?.assets.count, 25)
        XCTAssertEqual(Set(restored.assets.map(\.digest)), Set(outputs.keys))
        XCTAssertEqual(restored.events.first?.pending, journal.events.first?.pending)
        for asset in restored.assets {
            XCTAssertEqual(try MediaProcessor.digest(archive.blob(partition: "private", digest: asset.digest)), asset.digest)
        }
        try journal.undoAttachments()
        XCTAssertEqual(journal.library.inbox.count, 50); XCTAssertTrue(journal.events.isEmpty)
    }
}
