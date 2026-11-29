import UIKit

final class CatalogController: UITableViewController, UISearchResultsUpdating {
    private var games = [CloudTitle](), shown = [CloudTitle](), generation = UUID(), loading = false, signedKey: String?
    private var lastError: String?
    private var favorites = Set(UserDefaults.standard.stringArray(forKey: "cloudFavorites") ?? []), favoriteOnly = false
    private let search = UISearchController(searchResultsController: nil), status = UILabel(), cache = NSCache<NSURL, UIImage>()
    private var api: CloudAPI?
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Games"; tableView.backgroundColor = background; tableView.separatorColor = panel; tableView.rowHeight = 108
        navigationItem.searchController = search; navigationItem.hidesSearchBarWhenScrolling = false; search.searchResultsUpdater = self; search.obscuresBackgroundDuringPresentation = false; search.searchBar.barStyle = .black; search.searchBar.placeholder = "Search games or stores"; definesPresentationContext = true
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Favorites", style: .plain, target: self, action: #selector(toggleFilter))
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Server", style: .plain, target: self, action: #selector(chooseServer))
        refreshControl = UIRefreshControl(); refreshControl?.tintColor = mint; refreshControl?.addTarget(self, action: #selector(refresh), for: .valueChanged)
        status.textColor = muted; status.font = .systemFont(ofSize: 14); status.numberOfLines = 0; status.textAlignment = .center; status.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 130); tableView.tableHeaderView = status; status.text = "Sign in to load your NVIDIA catalog."
    }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); let stored = LegacyAccount.load(); let key = stored?.accessToken; if key != signedKey || (stored.map { AuthLifecycle.needsRefresh($0) } ?? false) || (games.isEmpty && !loading) { refresh() } }
    @objc private func refresh() {
        if loading { return }
        let key = LegacyAccount.load()?.accessToken
        if key != signedKey { games = []; cache.removeAllObjects(); update() }
        generation = UUID(); let current = generation; lastError = nil; loading = true
        status.text = "Checking saved NVIDIA authorization…"; refreshControl?.beginRefreshing()
        LegacyAccount.auth.fresh { [weak self] result in
            guard let self = self, self.generation == current else { return }
            switch result {
            case .failure(let error):
                self.api = nil; self.games = []; self.loading = false; self.lastError = error.localizedDescription + " Sign in again in Account if needed."; self.update(); self.refreshControl?.endRefreshing()
            case .success(let tokens): self.loadCatalog(tokens, current: current)
            }
        }
    }
    private func loadCatalog(_ tokens: LegacyTokens, current: UUID) {
        signedKey = tokens.accessToken
        let device = UserDefaults.standard.string(forKey: "legacyDeviceIdentifier") ?? UUID().uuidString; UserDefaults.standard.set(device, forKey: "legacyDeviceIdentifier")
        let client = CloudAPI(tokens, device: device); api = client; loading = true; status.text = "Loading NVIDIA catalog…"; refreshControl?.beginRefreshing()
        client.catalog(progress: { [weak self] n in guard let self = self, self.generation == current else { return }; self.status.text = "Loading \(client.catalogSource) • \(n) games" }, done: { [weak self] result in
            guard let self = self, self.generation == current else { return }; self.loading = false; self.refreshControl?.endRefreshing()
            guard LegacyAccount.load()?.accessToken == tokens.accessToken else { self.refresh(); return }
            switch result { case .success(let games): self.games = games; self.update(); case .failure(let error): self.lastError = error.localizedDescription; self.update() }
        })
    }
    @objc private func chooseServer() {
        guard let api = api, LegacyAccount.load()?.valid == true else { return }
        navigationItem.leftBarButtonItem?.isEnabled = false
        api.discoverRegions { [weak self] result in
            guard let self = self else { return }
            self.navigationItem.leftBarButtonItem?.isEnabled = true
            guard self.api === api, self.viewIfLoaded?.window != nil, self.presentedViewController == nil else { return }
            let options: [CloudRegion]
            let message: String
            switch result {
            case .success(let regions): options = regions; message = regions.isEmpty ? "No alternative NVIDIA locations were returned." : "Only choose a location available to your account in the official client. Current: \(api.regionLabel)"
            case .failure(let error): options = []; message = "Discovery failed: \(error.localizedDescription)"
            }
            let sheet = UIAlertController(title: "Server location", message: message, preferredStyle: .actionSheet)
            sheet.addAction(UIAlertAction(title: "Automatic", style: .default) { [weak self] _ in api.selectRegion(nil); self?.update() })
            for region in options { sheet.addAction(UIAlertAction(title: region.name, style: .default) { [weak self] _ in api.selectRegion(region); self?.update() }) }
            sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            sheet.popoverPresentationController?.barButtonItem = self.navigationItem.leftBarButtonItem
            self.present(sheet, animated: true)
        }
    }
    @objc private func toggleFilter() { favoriteOnly.toggle(); navigationItem.rightBarButtonItem?.title = favoriteOnly ? "All games" : "Favorites"; update() }
    func updateSearchResults(for searchController: UISearchController) { update() }
    private func update() { let q = (search.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines); shown = games.filter { $0.matches(q) && (!favoriteOnly || favorites.contains($0.id)) }; status.text = lastError.map { $0 + "\nPull to retry." } ?? "\(shown.count) games • \(api?.catalogSource ?? "NVIDIA catalog") • \(api?.regionLabel ?? "Automatic")"; tableView.reloadData() }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { shown.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "game") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "game")
        let game = shown[indexPath.row]; cell.backgroundColor = panel; cell.textLabel?.textColor = .white; cell.detailTextLabel?.textColor = muted; cell.textLabel?.text = game.title; cell.textLabel?.numberOfLines = 2; cell.detailTextLabel?.text = game.variants.map{$0.store}.joined(separator: " • "); cell.detailTextLabel?.numberOfLines = 2; cell.accessoryType = favorites.contains(game.id) ? .checkmark : .disclosureIndicator; cell.tintColor = mint
        let size = CGSize(width: 64, height: 90); UIGraphicsBeginImageContextWithOptions(size, true, 1); panel.setFill(); UIRectFill(CGRect(origin: .zero, size: size)); let blank = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); cell.imageView?.image = blank
        if let url = game.artwork { if let image = cache.object(forKey: url as NSURL) { cell.imageView?.image = image } else { URLSession.shared.dataTask(with: url) { [weak self, weak cell] data, _, _ in guard let data = data, let image = UIImage(data: data) else { return }; DispatchQueue.main.async { guard let self = self else { return }; UIGraphicsBeginImageContextWithOptions(size, true, 1); image.draw(in: CGRect(origin: .zero, size: size)); let thumb = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); if let thumb = thumb { self.cache.setObject(thumb, forKey: url as NSURL); if let cell = cell, let row = self.tableView.indexPath(for: cell)?.row, self.shown.indices.contains(row), self.shown[row].id == game.id { cell.imageView?.image = thumb; cell.setNeedsLayout() } } } }.resume() } }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true); let game = shown[indexPath.row]
        let variants = game.variants.map { variant in
            "\(variant.store) • ID \(variant.id) • Library: \(AccountDiagnosticsWire.label(variant.libraryStatus) ?? "unknown")\n\(LaunchReadiness.summary(variant))"
        }.joined(separator: "\n")
        let details = "Catalog state: \(AccountDiagnosticsWire.label(game.state) ?? "unknown")\nMinimum tier: \(AccountDiagnosticsWire.label(game.minimumTier) ?? "not reported")\n" + variants
        let alert = UIAlertController(title: game.title, message: String(game.description.prefix(220)) + "\n\n" + details, preferredStyle: .alert)
        for variant in game.variants { alert.addAction(UIAlertAction(title: "Play • \(variant.store)", style: .default) { [weak self] _ in self?.launch(game, variant: variant) }) }
        let saved = favorites.contains(game.id); alert.addAction(UIAlertAction(title: saved ? "Remove favorite" : "Add favorite", style: .default) { [weak self] _ in guard let self = self else { return }; if saved { self.favorites.remove(game.id) } else { self.favorites.insert(game.id) }; UserDefaults.standard.set(Array(self.favorites), forKey: "cloudFavorites"); self.update() }); alert.addAction(UIAlertAction(title: "Close", style: .cancel)); present(alert, animated: true)
    }
    private func launch(_ game: CloudTitle, variant: LaunchVariant) {
        guard let api = api, !loading else { return }
        loading = true; status.text = "Checking authorization before launch…"
        LegacyAccount.auth.fresh { [weak self] result in
            guard let self = self else { return }; self.loading = false; self.update()
            guard self.api === api, self.viewIfLoaded?.window != nil else { return }
            switch result {
            case .success(let tokens):
                // Re-fetch the personalized library if the account changed while the game picker was open.
                guard tokens.accessToken == self.signedKey else { self.refresh(); return }
                api.updateCredentials(tokens)
                self.navigationController?.pushViewController(StreamController(api: api, game: game, variant: variant), animated: true)
            case .failure(let error): self.lastError = error.localizedDescription; self.update()
            }
        }
    }

}
