import Foundation

// INPreferences und INVocabulary werfen eine ObjC-Exception, wenn com.apple.developer.siri fehlt --
// und die laesst sich aus Swift nicht fangen, die App bricht ab. Ein fehlendes oder veraltetes
// Provisioning-Profil darf aber nicht zum Absturz fuehren, also wird vorher nachgesehen.
// SecTask ist auf iOS nicht oeffentlich; die verlaessliche Quelle ist das eingebettete Profil.
nonisolated enum SiriEntitlement {
    static let key = "com.apple.developer.siri"

    static let isActive: Bool = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else {
            // Simulator und Debug-Builds ohne Profil: dort werden Berechtigungen nicht erzwungen.
            return true
        }
        return entitlements(inProfile: data)?[key] as? Bool ?? false
    }()

    static func entitlements(inProfile data: Data) -> [String: Any]? {
        guard let range = plistRange(in: data),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: range),
                  options: [],
                  format: nil
              ) as? [String: Any] else {
            return nil
        }
        return plist["Entitlements"] as? [String: Any]
    }

    // Das Profil ist CMS-signiert; die Rechte stehen als XML-Plist mittendrin.
    private static func plistRange(in data: Data) -> Range<Data.Index>? {
        guard let start = data.range(of: Data("<?xml".utf8))?.lowerBound,
              let end = data.range(of: Data("</plist>".utf8), in: start..<data.endIndex)?.upperBound else {
            return nil
        }
        return start..<end
    }
}
