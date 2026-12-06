import Foundation
import Testing
@testable import HalcyonPlatform

@Test func externalDiskImageRulesRejectUnsafeVolumes() {
    let image = disk("disk7", whole: true, kind: "Virtual", busProtocol: "Disk Image", ejectable: true)
    let volumeDisk = disk("disk7s1", whole: false, kind: "Virtual", parentWholeDisk: "disk7")
    let infos = [image.identifier: image, volumeDisk.identifier: volumeDisk]

    let networkVolume = volume(
        path: "/Volumes/Shared", device: "disk7s1", browsable: true, local: false)
    let hiddenVolume = volume(
        path: "/Volumes/Hidden", device: "disk7s1", browsable: false, local: true)
    let systemVolume = volume(
        path: "/Library/Developer/CoreSimulator/Volumes/Runtime", device: "disk7s1",
        browsable: true, local: true)

    #expect(ExternalDiskEjectRules.imageCandidates(for: networkVolume, diskInfos: infos) == nil)
    #expect(ExternalDiskEjectRules.imageCandidates(for: hiddenVolume, diskInfos: infos) == nil)
    #expect(ExternalDiskEjectRules.imageCandidates(for: systemVolume, diskInfos: infos) == nil)
}

@Test func externalDiskImageRulesAcceptOnlyDirectLocalBrowsableVolumes() {
    let image = disk("disk7", whole: true, kind: "Virtual", busProtocol: "Disk Image", ejectable: true)
    let volumeDisk = disk("disk7s1", whole: false, kind: "Virtual", parentWholeDisk: "disk7")
    let infos = [image.identifier: image, volumeDisk.identifier: volumeDisk]
    let volume = volume(path: "/Volumes/Archive", device: "disk7s1", browsable: true, local: true)

    let candidates = ExternalDiskEjectRules.imageCandidates(for: volume, diskInfos: infos)

    #expect(candidates == [
        ExternalDiskEjectRules.Candidate(rootIdentifier: "disk7", name: "Archive", kind: .diskImage),
    ])
}

@Test func externalDiskImageRulesResolveAPFSContainersToTheirImageRoot() throws {
    let mountedVolume = try observedDisk(
        "disk5s1", whole: false, mediaName: "", busProtocol: "Disk Image", ejectable: true,
        parentWholeDisk: "disk5",
        apfsPhysicalStores: [["APFSPhysicalStore": "disk4s1"]],
        additionalProperties: [
            "APFSContainerReference": "disk5",
            "Content": "41504653-0000-11AA-AA11-00306543ECAC",
            "FilesystemType": "apfs",
            "MountPoint": "/Volumes/APFS",
        ])
    let synthesizedContainer = try observedDisk(
        "disk5", whole: true, kind: "Virtual", mediaName: "Disk Image",
        busProtocol: "Disk Image", ejectable: true, parentWholeDisk: "disk5",
        apfsPhysicalStores: [["APFSPhysicalStore": "disk4s1"]],
        additionalProperties: [
            "APFSContainerReference": "disk5",
            "Content": "EF57347C-0000-11AA-AA11-00306543ECAC",
        ])
    let imagePartition = try observedDisk(
        "disk4s1", whole: false, mediaName: "", busProtocol: "Disk Image",
        ejectable: true, parentWholeDisk: "disk4",
        additionalProperties: [
            "APFSContainerReference": "disk5",
            "Content": "EF57347C-0000-11AA-AA11-00306543ECAC",
        ])
    let imageRoot = try observedDisk(
        "disk4", whole: true, kind: "Virtual", mediaName: "Disk Image",
        busProtocol: "Disk Image", ejectable: true, parentWholeDisk: "disk4",
        additionalProperties: ["Content": "GUID_partition_scheme"])
    let infos = [
        mountedVolume.identifier: mountedVolume,
        synthesizedContainer.identifier: synthesizedContainer,
        imagePartition.identifier: imagePartition,
        imageRoot.identifier: imageRoot,
    ]
    let volume = volume(path: "/Volumes/APFS", device: "disk5s1", browsable: true, local: true)

    let candidates = ExternalDiskEjectRules.imageCandidates(for: volume, diskInfos: infos)

    #expect(mountedVolume.apfsPhysicalStores == ["disk4s1"])
    #expect(synthesizedContainer.apfsPhysicalStores == ["disk4s1"])
    #expect(candidates?.map(\.rootIdentifier) == ["disk4"])
    #expect(!ExternalDiskEjectRules.isDiskImageRoot(synthesizedContainer))
}

@Test func externalDiskImageRulesResolveHFSAndFATImagesFromObservedPlists() throws {
    let hfsVolume = try observedDisk(
        "disk4s1", whole: false, mediaName: "", busProtocol: "Disk Image",
        ejectable: true, parentWholeDisk: "disk4",
        additionalProperties: [
            "Content": "Apple_HFS",
            "FilesystemType": "hfs",
            "MountPoint": "/Volumes/HFS",
        ])
    let hfsRoot = try observedDisk(
        "disk4", whole: true, kind: "Virtual", mediaName: "Disk Image",
        busProtocol: "Disk Image", ejectable: true, parentWholeDisk: "disk4",
        additionalProperties: ["Content": "GUID_partition_scheme"])
    let hfsCandidates = ExternalDiskEjectRules.imageCandidates(
        for: volume(path: "/Volumes/HFS", device: "disk4s1", browsable: true, local: true),
        diskInfos: [hfsVolume.identifier: hfsVolume, hfsRoot.identifier: hfsRoot])

    let fatVolume = try observedDisk(
        "disk4s1", whole: false, mediaName: "", busProtocol: "Disk Image",
        ejectable: true, parentWholeDisk: "disk4",
        additionalProperties: [
            "Content": "DOS_FAT_32",
            "FilesystemType": "msdos",
            "MountPoint": "/Volumes/NO NAME",
        ])
    let fatRoot = try observedDisk(
        "disk4", whole: true, kind: "Virtual", mediaName: "Disk Image",
        busProtocol: "Disk Image", ejectable: true, parentWholeDisk: "disk4",
        additionalProperties: ["Content": "FDisk_partition_scheme"])
    let fatCandidates = ExternalDiskEjectRules.imageCandidates(
        for: volume(path: "/Volumes/NO NAME", device: "disk4s1", browsable: true, local: true),
        diskInfos: [fatVolume.identifier: fatVolume, fatRoot.identifier: fatRoot])

    #expect(hfsCandidates?.map(\.rootIdentifier) == ["disk4"])
    #expect(fatCandidates?.map(\.rootIdentifier) == ["disk4"])
}

@Test func externalDiskImageRulesRejectInternalImageRoots() {
    let internalRoot = disk(
        "disk0", whole: true, internalDisk: true, kind: "Virtual",
        busProtocol: "Disk Image", ejectable: true)
    let volumeDisk = disk("disk0s1", whole: false, kind: "Virtual", parentWholeDisk: "disk0")
    let infos = [internalRoot.identifier: internalRoot, volumeDisk.identifier: volumeDisk]
    let volume = volume(path: "/Volumes/Internal", device: "disk0s1", browsable: true, local: true)

    #expect(ExternalDiskEjectRules.imageCandidates(for: volume, diskInfos: infos) == nil)
}

@Test func externalDiskPhysicalRulesAcceptListedExternalPhysicalDisksOnly() {
    let external = disk("disk8", whole: true, kind: "Physical", mediaName: "Backup Drive")
    let internalDisk = disk("disk0", whole: true, internalDisk: true, kind: "Physical")

    #expect(ExternalDiskEjectRules.physicalCandidate(
        for: external, externalIdentifiers: ["disk8"]) ==
        ExternalDiskEjectRules.Candidate(rootIdentifier: "disk8", name: "Backup Drive", kind: .physical))
    #expect(ExternalDiskEjectRules.physicalCandidate(
        for: internalDisk, externalIdentifiers: ["disk0"]) == nil)
    #expect(ExternalDiskEjectRules.physicalCandidate(
        for: external, externalIdentifiers: []) == nil)
}

private func volume(
    path: String,
    device: String,
    browsable: Bool,
    local: Bool
) -> ExternalDiskVolumeInfo {
    ExternalDiskVolumeInfo(
        mountPath: path,
        deviceIdentifier: device,
        name: path.split(separator: "/").last.map(String.init) ?? "",
        isBrowsable: browsable,
        isLocal: local)
}

private func disk(
    _ identifier: String,
    whole: Bool,
    internalDisk: Bool = false,
    kind: String,
    mediaName: String? = nil,
    busProtocol: String? = nil,
    ejectable: Bool? = nil,
    parentWholeDisk: String? = nil,
    apfsPhysicalStores: [String]? = nil
) -> ExternalDiskInfo {
    ExternalDiskInfo(
        identifier: identifier,
        whole: whole,
        internalDisk: internalDisk,
        kind: kind,
        mediaName: mediaName,
        busProtocol: busProtocol,
        ejectable: ejectable,
        parentWholeDisk: parentWholeDisk,
        apfsPhysicalStores: apfsPhysicalStores)
}
private func observedDisk(
    _ identifier: String,
    whole: Bool,
    internalDisk: Bool = false,
    kind: String? = nil,
    mediaName: String? = nil,
    busProtocol: String? = nil,
    ejectable: Bool? = nil,
    parentWholeDisk: String? = nil,
    apfsPhysicalStores: [[String: String]]? = nil,
    additionalProperties: [String: Any] = [:]
) throws -> ExternalDiskInfo {
    var properties: [String: Any] = [
        "DeviceIdentifier": identifier,
        "WholeDisk": whole,
        "Internal": internalDisk,
    ]
    if let kind { properties["VirtualOrPhysical"] = kind }
    if let mediaName { properties["MediaName"] = mediaName }
    if let busProtocol { properties["BusProtocol"] = busProtocol }
    if let ejectable { properties["Ejectable"] = ejectable }
    if let parentWholeDisk { properties["ParentWholeDisk"] = parentWholeDisk }
    if let apfsPhysicalStores { properties["APFSPhysicalStores"] = apfsPhysicalStores }
    for (key, value) in additionalProperties {
        properties[key] = value
    }
    let data = try PropertyListSerialization.data(
        fromPropertyList: properties, format: .xml, options: 0)
    return try PropertyListDecoder().decode(ExternalDiskInfo.self, from: data)
}
