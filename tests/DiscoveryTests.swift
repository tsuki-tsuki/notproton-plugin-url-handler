import Foundation
@main struct DiscoveryTests {
 static func main() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("discovery-\(UUID())")
  defer { try? fm.removeItem(at: root) }
  let steam = root.appendingPathComponent("Steam"), np = root.appendingPathComponent("NotProton")
  func put(_ path: String, _ text: String) throws { let u = root.appendingPathComponent(path); try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(text.utf8).write(to: u) }
  try put("Steam/steamapps/libraryfolders.vdf", "\"libraryfolders\" { \"0\" { \"path\" \"\(steam.path)\" } \"1\" { \"path\" \"\(root.path)/Offline\" } }")
  try put("Steam/steamapps/appmanifest_42.acf", "\"AppState\" { \"appid\" \"42\" \"name\" \"Same Name\" }")
  try put("Steam/steamapps/appmanifest_43.acf", "\"AppState\" { \"appid\" \"43\" \"name\" \"Same Name\" }")
  try fm.createDirectory(at: steam.appendingPathComponent("steamapps/compatdata/42/pfx"), withIntermediateDirectories: true)
  let other = root.appendingPathComponent("Library \"Two\"")
  let escaped = other.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
  try put("Steam/steamapps/libraryfolders.vdf", "\"libraryfolders\" { \"1\" { \"path\" \"\(escaped)\" } \"2\" { \"path\" \"\(root.path)/Offline\" } }")
  try fm.createDirectory(at: other.appendingPathComponent("steamapps/compatdata/00042/pfx"), withIntermediateDirectories: true)
  let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Launcher Fallback"], format: .xml, options: 0)
  let info = np.appendingPathComponent("launchers/99/Game.app/Contents/Info.plist")
  try fm.createDirectory(at: info.deletingLastPathComponent(), withIntermediateDirectories: true); try plist.write(to: info)
  try fm.createDirectory(at: steam.appendingPathComponent("steamapps/compatdata/99/pfx"), withIntermediateDirectories: true)
  try fm.createDirectory(at: steam.appendingPathComponent("steamapps/compatdata/template/pfx"), withIntermediateDirectories: true)
  var result = SteamDiscovery.discover(steam: steam, notproton: np)
  assert(result.targets.count == 4); assert(result.targets.filter { $0.appID == "42" }.count == 2); assert(result.targets.first { $0.appID == "99" }?.name == "Launcher Fallback"); assert(result.targets.first { $0.appID == "42" }?.prefix != nil)
  assert(result.targets.first { $0.appID == "43" }?.prefix == nil); assert(!result.warnings.isEmpty)
  var data = Data([0]); data.append(Data("shortcuts\0".utf8)); data.append(0); data.append(Data("0\0".utf8)); data.append(2); data.append(Data("appid\0".utf8)); let id: UInt32 = 0x80000001
  for i in 0..<4 { data.append(UInt8((id >> (i * 8)) & 255)) }
  data.append(1); data.append(Data("AppName\0Shortcut\0".utf8)); data.append(contentsOf: [8,8])
  let shortcut = steam.appendingPathComponent("userdata/123/config/shortcuts.vdf")
  try fm.createDirectory(at: shortcut.deletingLastPathComponent(), withIntermediateDirectories: true); try data.write(to: shortcut)
  result = SteamDiscovery.discover(steam: steam, notproton: np)
  let target = result.targets.first { $0.appID == String(id) }!
  assert(target.launchID == String((UInt64(id) << 32) | 0x02000000)); assert(target.name == "Shortcut")
  let second = steam.appendingPathComponent("userdata/456/config/shortcuts.vdf")
  try fm.createDirectory(at: second.deletingLastPathComponent(), withIntermediateDirectories: true)
  var secondData = data
  let oldName = Data("Shortcut".utf8), newName = Data("Account2".utf8)
  if let range = secondData.range(of: oldName) { secondData.replaceSubrange(range, with: newName) }
  // A second account with a different compatibility ID must remain independently selectable.
  let idOffset = 1 + "shortcuts".utf8.count + 1 + 1 + 2 + 1 + "appid".utf8.count + 1
  secondData[idOffset] = 2
  try secondData.write(to: second)
  result = SteamDiscovery.discover(steam: steam, notproton: np)
  assert(result.targets.contains { $0.appID == "2147483650" && $0.name == "Account2" })
  try Data([0,1,2]).write(to: shortcut)
  result = SteamDiscovery.discover(steam: steam, notproton: np)
  assert(result.warnings.contains { $0.contains("shortcuts") })
  print("discovery: all tests passed (manifest names, duplicate names, prefixes, uninitialized targets, offline library, binary shortcuts, launch IDs, malformed input)")
 }
}
