import Foundation
import Darwin
@main struct BackendTests {
 final class Recorder: @unchecked Sendable {
  var fail=false
  func run(_ executable:URL,_ args:[String],_ env:[String:String]) throws -> String {
   if fail && args.first=="--apply-config" { throw RouteConfigurationError(message:"Simulated registration failure") }
   if args.first=="--apply-config" {
    try Data(contentsOf:URL(fileURLWithPath:args[1])).write(to:URL(fileURLWithPath:env["NP_URL_ROOT"]!).appendingPathComponent("routes.json"),options:.atomic)
   }
   return "no default handler\n"
  }
 }
 static func main() throws {
  let fm=FileManager.default,tmp=fm.temporaryDirectory.appendingPathComponent("url-backend-"+UUID().uuidString)
  defer { try? fm.removeItem(at:tmp) }
  let support=tmp.appendingPathComponent("support"),payload=tmp.appendingPathComponent("payload"),prefix=tmp.appendingPathComponent("game/pfx")
  try fm.createDirectory(at:payload,withIntermediateDirectories:true)
  try fm.createDirectory(at:prefix,withIntermediateDirectories:true)
  for n in ["url-handler","url-handler.dylib","url-handler.conf"] { try Data(("payload-"+n).utf8).write(to:payload.appendingPathComponent(n)) }
  let record=Recorder(),backend=ManagerBackend(support:support,payload:payload,run:{try record.run($0,$1,$2)})
  let routes=["example-login":Route(appID:"42",launchID:"42",launchOnDemand:false,prefix:prefix.path)]
  let initial=try backend.snapshot();assert(!initial.installed)
  assert(!fm.fileExists(atPath:support.path),"reading status must not install anything")
  try backend.apply(routes)
  let saved=try backend.loadRoutes();assert(saved==routes)
  let status=try backend.snapshot();assert(status.installed)
  let descriptor=support.appendingPathComponent("plugins/40-url-handler.conf")
  try Data("local AppID restrictions".utf8).write(to:descriptor)
  let customized=try backend.snapshot()
  assert(customized.descriptorCustomized && !customized.backupDirectory.isEmpty,"custom descriptor replacement was not disclosed")
  try backend.repair()
  let lock=open(backend.root.appendingPathComponent(".registry-lock").path,O_CREAT|O_RDWR,0o600)
  assert(lock>=0 && flock(lock,LOCK_EX|LOCK_NB)==0)
  var rejected=false
  do {try backend.apply([:])}catch{rejected=true}
  flock(lock,LOCK_UN);close(lock)
  assert(rejected,"manager overwrote a concurrent CLI registry transaction")
  record.fail=true
  do { try backend.apply([:]);assertionFailure("failed registration reported success") } catch {}
  let recovered=try backend.loadRoutes();assert(recovered==routes,"failed apply lost routes")
  record.fail=false;try backend.reset()
  let empty=try backend.loadRoutes();assert(empty.isEmpty)
  assert(fm.fileExists(atPath:descriptor.path),"reset removed plugin")
  try Data("broken configuration".utf8).write(to:backend.root.appendingPathComponent("routes.json"))
  try backend.reset() // Explicit reset must also recover a corrupted route file.
  try backend.uninstall()
  assert(!fm.fileExists(atPath:descriptor.path));assert(fm.fileExists(atPath:prefix.path),"uninstall deleted game prefix")
  assert(fm.fileExists(atPath:support.appendingPathComponent("backups/url-handler-manager").path))
  print("Backend install, failed apply, reset, backup and uninstall passed")
 }
}
