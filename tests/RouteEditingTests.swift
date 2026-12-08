import Foundation
@main struct RouteEditingTests {
 static func main() {
  let legacy=Route(appID:"42",launchID:"123456",launchOnDemand:false)
  let target=GameTarget(appID:"42",launchID:"42",name:"Game",prefix:"/tmp/prefix",library:"/tmp")
  let bound=RouteEditing.resolve(original:legacy,target:target,launchOnDemand:true)
  assert(bound?.prefix==RouteConfiguration.canonicalPrefix("/tmp/prefix"))
  assert(bound?.launchID=="123456")
  assert(RouteEditing.resolve(original:legacy,target:nil,launchOnDemand:false)==nil,"ambiguous legacy route allowed without a prefix choice")
  let fm=FileManager.default,dir=fm.temporaryDirectory.appendingPathComponent("route-alias-"+UUID().uuidString)
  try! fm.createDirectory(at:dir,withIntermediateDirectories:true)
  defer{try? fm.removeItem(at:dir)}
  let aliased=dir.path.hasPrefix("/private/tmp/") ? dir.path.replacingOccurrences(of:"/private/tmp/",with:"/tmp/") : dir.path.replacingOccurrences(of:"/tmp/",with:"/private/tmp/")
  let discovered=GameTarget(appID:"42",launchID:"42",name:"Game",prefix:dir.path,library:"test")
  let imported=Route(appID:"42",launchID:"42",launchOnDemand:false,prefix:aliased)
  assert(RouteEditing.matching(imported,targets:[discovered])?.id==discovered.id,"filesystem aliases broke route target matching")
  print("Route editor: legacy exact-prefix upgrade and ambiguity passed")
 }
}
