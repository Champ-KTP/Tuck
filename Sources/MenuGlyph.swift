import AppKit

/// Monochrome shortcut images only. The system menu and the chooser
/// keep the app's original artwork. No screen pixels or saved image files.
@MainActor
enum MenuGlyph {
    private static let cache: NSCache<NSString,NSImage> = {
        let cache = NSCache<NSString,NSImage>()
        cache.countLimit = 24
        return cache
    }()

    // A short set of neutral names for apps we have never seen. Avoid
    // enumerating resources or trying to infer a live state from filenames.
    private static let candidates = [
        "MenuBarIconTemplate", "MenuBarTemplate", "StatusItemTemplate", "StatusBarIconTemplate",
        "StatusIconTemplate", "TrayIconTemplate", "TrayTemplate", "MenuExtraTemplate",
        "MenuBarIcon", "StatusItemIcon", "StatusBarIcon", "StatusIcon", "TrayIcon",
        "menuBarIcon", "statusItemIcon", "statusBarIcon", "statusIcon", "trayIcon"
    ]

    static func template(id: String, lookup: (String) -> NSImage?) -> NSImage? {
        func valid(_ name: String) -> NSImage? {
            guard let image = lookup(name), image.isTemplate,
                  (4...96).contains(image.size.width), (4...96).contains(image.size.height) else {return nil}
            return mask(image,template:true)
        }
        // Known neutral resources take precedence over generic names.
        let preferred: String? = switch id {
        case "com.openai.sky.app": "DotOutline"
        case "com.openai.codex": "chatgptTemplate"
        case "pro.betterdisplay.BetterDisplay": "BetterDisplayStatus"
        case "com.superduper.superwhisper": "Icon"
        default: nil
        }
        if let preferred, let result = valid(preferred) {return result}
        for name in candidates {
            if let result = valid(name) {return result}
        }
        return nil
    }

    /// Access only named template images from an installed local app or
    /// its menu helper. Never load its executable or read its preferences.
    private static func supplied(by app: NSRunningApplication) -> NSImage? {
        guard let id = app.bundleIdentifier, Plan.eligible(id),
              let url = app.bundleURL, url.isFileURL, url.pathExtension == "app",
              url.path.hasPrefix("/Applications/") || url.path.hasPrefix(NSHomeDirectory()+"/Applications/"),
              url.resolvingSymlinksInPath().path == url.path,
              let bundle = Bundle(url:url), bundle.bundleIdentifier == id,
              let resources = bundle.resourceURL,
              resources.resolvingSymlinksInPath().path == url.appendingPathComponent("Contents/Resources").path
        else { return nil }
        return template(id:id) { bundle.image(forResource:$0) }
    }

    static func image(id: String, owner: String, name: String, side: CGFloat) -> NSImage {
        let app = NSRunningApplication.runningApplications(withBundleIdentifier:owner).first
        let helper = id == owner ? app : NSRunningApplication.runningApplications(withBundleIdentifier:id).first
        let key = "\(owner)|\(app?.processIdentifier ?? 0)|\(id)|\(helper?.processIdentifier ?? 0)" as NSString
        let base: NSImage
        if let hit = cache.object(forKey:key) {
            base = hit
        } else {
            let template = helper.flatMap(supplied) ?? (id == owner ? nil : app.flatMap(supplied))
            base = template ?? (app?.icon ?? helper?.icon).flatMap { mask($0,template:$0.isTemplate) } ?? initial(name)
            if app != nil || helper != nil { cache.setObject(base,forKey:key) }
        }
        let image = (base.copy() as? NSImage) ?? initial(name)
        let factor = side / max(1,base.size.width,base.size.height)
        image.size = NSSize(width:round(base.size.width*factor*2)/2,height:round(base.size.height*factor*2)/2)
        image.isTemplate = true
        image.accessibilityDescription = name
        return image
    }

    private static func initial(_ name: String) -> NSImage {
        let mark = name.first { $0.isLetter || $0.isNumber }.map(String.init) ?? "•"
        let image = NSImage(size:NSSize(width:32,height:32),flipped:false) { bounds in
            let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:28,weight:.semibold),
                                                       .foregroundColor:NSColor.black]
            let size = mark.size(withAttributes:attrs)
            mark.draw(at:NSPoint(x:bounds.midX-size.width/2,y:bounds.midY-size.height/2),withAttributes:attrs)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// A small, bounded alpha mask keeps the visible mark at the same optical
    /// size even when the original image has generous transparent margins.
    static func mask(_ icon: NSImage, template: Bool) -> NSImage? {
        let unit = template ? 1 : 2
        let n = 64 * unit
        let extent = max(icon.size.width, icon.size.height)
        guard extent > 0, extent.isFinite, icon.size.width > 0, icon.size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,
                    samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:4*n,bitsPerPixel:32),
              let data = bitmap.bitmapData, let ctx = NSGraphicsContext(bitmapImageRep:bitmap) else { return nil }
        let scale = CGFloat(n) / extent
        let w = icon.size.width*scale, h = icon.size.height*scale
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.clear(CGRect(x:0,y:0,width:n,height:n))
        ctx.imageInterpolation = .high
        icon.draw(in:CGRect(x:(CGFloat(n)-w)/2,y:(CGFloat(n)-h)/2,width:w,height:h),from:.zero,operation:.copy,fraction:1)
        NSGraphicsContext.restoreGraphicsState()

        func bounds(_ threshold: UInt8) -> CGRect? {
            var a = n, b = n, c = -1, d = -1
            for i in 0..<(n*n) where data[4*i+3] > threshold {
                let x = i%n, y = i/n
                a = min(a,x); b = min(b,y); c = max(c,x); d = max(d,y)
            }
            guard c-a >= 3, d-b >= 3 else { return nil }
            return CGRect(x:a,y:b,width:c-a+1,height:d-b+1)
        }
        if !template {
            // Estimate the launcher tile's background on its two outer rails.
            // Preserve internal contrast; simply tinting the entire app icon
            // would turn most new apps into indistinguishable solid squares.
            guard let box = bounds(200), box.width >= CGFloat(20*unit), box.height >= CGFloat(20*unit) else { return nil }
            let l = Int(box.minX), t = Int(box.minY), r = Int(box.maxX), b = Int(box.maxY)
            func rgb(_ i: Int) -> SIMD3<Float> {
                SIMD3(Float(data[4*i]),Float(data[4*i+1]),Float(data[4*i+2]))
            }
            func rail(_ y: Int) -> SIMD3<Float> {
                var values = [SIMD3<Float>]()
                for row in (y-3*unit)...(y+3*unit) {
                    for x in [l+2*unit,r-2*unit-1] { values.append(rgb(row*n+x)) }
                }
                var result = SIMD3<Float>.zero
                for ch in 0..<3 { result[ch] = values.map { $0[ch] }.sorted()[values.count/2] }
                return result
            }
            let low = t + (b-t)/4, high = b - (b-t)/4
            var top = rail(low)
            let bottom = rail(high)
            // An edge-to-edge logo may cover the upper rail. In that case
            // avoid fitting an artificial gradient through the foreground.
            let delta = top-bottom
            if max(abs(delta.x),abs(delta.y),abs(delta.z)) > 72 { top = bottom }
            let slope = (bottom-top)/Float(high-low)
            var contrast = [Float](repeating:0,count:n*n)
            var peak: Float = 0
            let gap = 2*unit
            for y in (t+gap)..<(b-gap) {
                let bg = top + slope * Float(y-low)
                for x in (l+gap)..<(r-gap) {
                    let i = y*n+x
                    guard data[4*i+3] > 218, data[4*(i-gap)+3] > 192, data[4*(i+gap)+3] > 192,
                          data[4*(i-n*gap)+3] > 192, data[4*(i+n*gap)+3] > 192 else {continue}
                    let delta = rgb(i)-bg
                    let a = abs(delta.x), b = abs(delta.y), c = abs(delta.z)
                    let distance = (max(a,b,c)*2+a+b+c)/5
                    contrast[i] = distance
                    peak = max(peak,distance)
                }
            }
            guard peak >= 32 else {return nil}
            let cutoff = max(18,peak*0.15)
            var ink = 0
            for i in contrast.indices {
                let a = max(0,min(1,(contrast[i]-cutoff)/(peak*0.34)))
                let strength = a * (0.52 + 0.48*contrast[i]/peak)
                if strength > 0.4 {ink += 1}
                data[4*i] = 0; data[4*i+1] = 0; data[4*i+2] = 0
                data[4*i+3] = UInt8(clamping:Int(strength*255))
            }
            guard ink > 45*unit*unit, ink*10 < (r-l)*(b-t)*7 else {return nil}
        }
        guard let box = bounds(42), let cg = bitmap.cgImage?.cropping(to:box) else {return nil}
        let result = NSImage(cgImage:cg,size:CGSize(width:box.width/CGFloat(unit),height:box.height/CGFloat(unit)))
        result.isTemplate = true
        return result
    }
}
