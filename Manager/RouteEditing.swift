import Foundation

enum RouteEditing {
    static func matching(_ route:Route,targets:[GameTarget])->GameTarget? {
        let matches=targets.filter{$0.appID==route.appID}
        if let prefix=route.prefix {
            let canonical=RouteConfiguration.canonicalPrefix(prefix)
            return matches.first{target in target.prefix.map{RouteConfiguration.canonicalPrefix($0)==canonical} ?? false}
        }
        return matches.count==1 ? matches.first : nil
    }
    static func resolve(original:Route?,target:GameTarget?,launchOnDemand:Bool)->Route? {
        if let target,let prefix=target.prefix {
            return Route(appID:target.appID,launchID:original?.appID == target.appID ? original!.launchID : target.launchID,
                         launchOnDemand:launchOnDemand,prefix:RouteConfiguration.canonicalPrefix(prefix))
        }
        guard let original,original.prefix != nil else{return nil}
        return Route(appID:original.appID,launchID:original.launchID,launchOnDemand:launchOnDemand,prefix:original.prefix)
    }
}
