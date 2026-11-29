import UIKit

let background = UIColor(red: 0.055, green: 0.075, blue: 0.09, alpha: 1)
let panel = UIColor(red: 0.10, green: 0.13, blue: 0.15, alpha: 1)
let mint = UIColor(red: 0.34, green: 0.90, blue: 0.65, alpha: 1)
let muted = UIColor(white: 0.72, alpha: 1)

@UIApplicationMain
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let tabs = UITabBarController()
        let catalog = CatalogController()
        let settings = SettingsController(style: .grouped)
        func wrap(_ controller: UIViewController, _ title: String) -> UINavigationController {
            let nav = UINavigationController(rootViewController: controller)
            nav.tabBarItem.title = title
            nav.navigationBar.barStyle = .black
            nav.navigationBar.barTintColor = background
            nav.navigationBar.tintColor = mint
            nav.navigationBar.titleTextAttributes = [.foregroundColor: UIColor.white]
            nav.navigationBar.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
            nav.navigationBar.prefersLargeTitles = true
            return nav
        }
        let library = wrap(catalog, "Games")
        library.tabBarItem = UITabBarItem(tabBarSystemItem: .search, tag: 0)
        library.tabBarItem.title = "Games"
        let preferences = wrap(settings, "Settings")
        preferences.tabBarItem = UITabBarItem(tabBarSystemItem: .more, tag: 1)
        preferences.tabBarItem.title = "Settings"
        let account = wrap(AccountController(), "Account")
        account.tabBarItem = UITabBarItem(tabBarSystemItem: .contacts, tag: 2)
        account.tabBarItem.title = "Account"
        tabs.viewControllers = [library, account, preferences]
        tabs.tabBar.barStyle = .black
        tabs.tabBar.barTintColor = background
        tabs.tabBar.tintColor = mint
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = tabs
        window?.makeKeyAndVisible()
        return true
    }
}
