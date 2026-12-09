import Foundation
import Darwin
@main struct ManagerIntegration {
 static func main() throws {
  let fm=FileManager.default
  let base=fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/notproton/.manager-test-"+UUID().uuidString)
  try fm.createDirectory(at:base,withIntermediateDirectories:true)
  let payload=URL(fileURLWithPath:CommandLine.arguments[1])
  let backend=ManagerBackend(support:base.appendingPathComponent("support"),payload:payload)
  let second=ManagerBackend(support:base.appendingPathComponent("other-support"),payload:payload)
  defer {
   for b in [backend,second] {try? b.reset();try? b.uninstall()}
   try? fm.removeItem(at:base)
  }
  let prefix=base.appendingPathComponent("game/pfx")
  try fm.createDirectory(at:prefix,withIntermediateDirectories:true)
  let scheme="npurlmanager-\(getpid())"
  let routes=[scheme:Route(appID:"42",launchID:"42",launchOnDemand:false,prefix:prefix.path)]
  try backend.apply(routes)
  let descriptorText=try String(contentsOf:backend.descriptor,encoding:.utf8)
  assert(descriptorText.contains("apps = 42"))
  let first=try backend.snapshot();assert(first.installed && !first.needsRepair && first.associations[scheme]=="Registered")
  do {try second.apply(routes);assertionFailure("another app's default was replaced without takeover")}catch{}
  let afterConflict=try backend.loadRoutes();assert(afterConflict==routes)
  let unchanged=try second.loadRoutes();assert(unchanged.isEmpty)
  let current=try backend.snapshot();assert(current.associations[scheme]=="Registered")
  try second.apply(routes,allowTakeover:true)
  let replaced=try second.snapshot();assert(replaced.associations[scheme]=="Registered")
  try second.reset();try second.uninstall()
  try backend.repair()
  let restored=try backend.snapshot();assert(restored.associations[scheme]=="Registered")
  let sessions=backend.root.appendingPathComponent("sessions")
  try fm.createDirectory(at:sessions,withIntermediateDirectories:true)
  let lease=sessions.appendingPathComponent("42.\(getpid())")
  try Data("test".utf8).write(to:lease)
  do {try backend.uninstall();assertionFailure("uninstalled an active session")}catch{}
  try fm.removeItem(at:lease)
  try backend.reset()
  let empty=try backend.loadRoutes();assert(empty.isEmpty)
  assert(!fm.fileExists(atPath:backend.descriptor.path))
  assert(fm.fileExists(atPath:backend.root.appendingPathComponent("url-handler.dylib").path))
  try backend.uninstall()
  assert(!fm.fileExists(atPath:backend.descriptor.path))
  assert(fm.fileExists(atPath:prefix.path))
  print("Manager live integration: install, registration, conflict, explicit takeover, repair, active-session guard, reset and uninstall passed")
 }
}
