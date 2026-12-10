import AppKit

// Pixel evidence complements OCR: quotes are gray text beside a vertical rule;
// known inline emoji are matched before OCR and reinserted in reading order.
struct MessagePixels {
    let width: Int
    let height: Int
    var bytes: [UInt8]

    init(_ image: CGImage) {
        width = image.width; height = image.height
        bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let i = (max(0, min(height - 1, y)) * width + max(0, min(width - 1, x))) * 4
        return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
    }
    func green(_ x: Int, _ y: Int) -> Bool {
        let (r,g,b) = rgb(x,y)
        return g > 170 && g > r + 25 && g > b + 20
    }
    func rect(_ line: OCRLine) -> CGRect {
        CGRect(x: line.x * Double(width), y: line.y * Double(height),
               width: line.width * Double(width), height: line.height * Double(height))
    }
    func grayText(_ line: OCRLine) -> Bool {
        let box = rect(line)
        var gray = 0, dark = 0
        for y in max(0,Int(box.minY))..<min(height,Int(box.maxY)+1) {
            for x in max(0,Int(box.minX))..<min(width,Int(box.maxX)+1) {
                let (r,g,b) = rgb(x,y)
                if max(r,g,b) - min(r,g,b) < 25 {
                    if r < 100 { dark += 1 }
                    if r >= 110 && r < 195 { gray += 1 }
                }
            }
        }
        return gray > 12 && gray > dark * 4
    }
    func filterQuotes(_ lines: [OCRLine]) -> [OCRLine] {
        var regions: [CGRect] = []
        for line in lines where line.text.range(of: #"^.{1,40}[:：]"#, options: .regularExpression) != nil && grayText(line) {
            let box = rect(line)
            let midY = Int(box.midY)
            // Require a narrow light-gray rule spanning at least one text line.
            for x in 2..<(width - 2) {
                func rule(_ y: Int) -> Bool {
                    let (r,g,b) = rgb(x,y)
                    let (lr,lg,lb) = rgb(x-4,y)
                    let (rr,rg,rb) = rgb(x+4,y)
                    return r > 190 && r < 235 && abs(r-g)<8 && abs(g-b)<8 &&
                        max(lr,lg,lb) > r+8 && max(rr,rg,rb) > r+8
                }
                guard rule(midY) else { continue }
                var top = midY, bottom = midY
                while top > 0 && rule(top-1) { top -= 1 }
                while bottom+1 < height && rule(bottom+1) { bottom += 1 }
                guard Double(bottom-top) >= box.height * 1.1,
                      Double(top) <= box.minY+box.height*0.4,
                      abs(Double(x)-box.minX) < box.height * 30 else { continue }
                // The rule may be on either side. Use the sender anchor for the other edge.
                let left = min(Double(x), box.minX)-3
                let textRight = lines.filter {
                    grayText($0) && rect($0).midY >= Double(top) && rect($0).midY <= Double(bottom)
                }.map { rect($0).maxX }.max() ?? box.maxX
                let right = Double(x) > box.maxX ? Double(x)+3 : min(Double(width),textRight+box.height*4)
                regions.append(CGRect(x: left, y: Double(top)-3, width: right-left, height: Double(bottom-top)+6))
                break
            }
        }
        return lines.filter { line in
            !regions.contains { $0.contains(CGPoint(x: rect(line).midX, y: rect(line).midY)) }
        }.map { line in
            var result = line
            let box = rect(line)
            var greenCount = 0, total = 0
            for y in stride(from: Int(box.minY), through: Int(box.maxY), by: 3) {
                for x in stride(from: Int(box.minX), through: Int(box.maxX), by: 3) {
                    total += 1
                    if green(x,y) { greenCount += 1 }
                }
            }
            if greenCount * 3 > total { result.speaker = .myself }
            return result
        }
    }

    func pictureMessages() -> [OCRLine] {
        // Connected, densely colored rectangles distinguish photos from sparse
        // text on a uniform bubble. Work on a small grid to bound scan cost.
        let step = max(3, width / 250)
        let columns = width / step, rows = height / step
        guard columns > 0, rows > 0 else { return [] }
        var active = [Bool](repeating:false,count:columns*rows)
        for y in 0..<rows { for x in 0..<columns {
            let (r,g,b) = rgb(x*step,y*step)
            active[y*columns+x] = min(r,g,b) < 225 && !green(x*step,y*step)
        } }
        var components: [(CGRect,Int)] = []
        for start in active.indices where active[start] {
            active[start] = false
            var queue = [start], cursor = 0
            var left=start%columns, right=left, top=start/columns, bottom=top
            while cursor < queue.count {
                let index=queue[cursor]; cursor += 1
                let x=index%columns, y=index/columns
                left=min(left,x); right=max(right,x); top=min(top,y); bottom=max(bottom,y)
                for (nx,ny) in [(x-1,y),(x+1,y),(x,y-1),(x,y+1)] where nx>=0 && nx<columns && ny>=0 && ny<rows {
                    let next=ny*columns+nx
                    if active[next] { active[next]=false; queue.append(next) }
                }
            }
            components.append((CGRect(x:left*step,y:top*step,width:(right-left+1)*step,height:(bottom-top+1)*step),queue.count))
        }
        var messages: [OCRLine] = []
        for (box,count) in components {
            guard box.width >= max(100,Double(width)*0.18), box.height >= 90,
                  Double(count*step*step)/(box.width*box.height) > 0.55 else { continue }
            var colors = Set<Int>()
            for y in stride(from:Int(box.minY),to:Int(box.maxY),by:step) {
                for x in stride(from:Int(box.minX),to:Int(box.maxX),by:step) {
                    let (r,g,b)=rgb(x,y)
                    colors.insert((r/32)*64+(g/32)*8+b/32)
                }
            }
            guard colors.count >= 35 else { continue }
            // A neighboring avatar establishes the sender even in a cropped image.
            let avatars = components.map { $0.0 }.filter {
                $0.width >= 24 && $0.width <= box.width*0.3 && $0.height >= 24 &&
                $0.height <= $0.width*1.4 && $0.height >= $0.width*0.7 &&
                abs($0.minY-box.minY) <= max(12,$0.height*0.3)
            }
            let leftAvatar = avatars.contains { $0.maxX < box.minX && box.minX-$0.maxX < Double(width)*0.12 }
            let rightAvatar = avatars.contains { $0.minX > box.maxX && $0.minX-box.maxX < Double(width)*0.12 }
            guard leftAvatar != rightAvatar else { continue }
            messages.append(OCRLine(text:"[图片]",confidence:1,x:box.minX/Double(width),y:box.minY/Double(height),
                width:box.width/Double(width),height:box.height/Double(height),speaker:leftAvatar ? .other : .myself))
        }
        return messages
    }

    func emojis() -> [CGRect] {
        let template = [UInt8](Data(base64Encoded: "nvOgne+clZNJsLdc6MNJxphD4siO//fQ//bQ+Oeuuo1D5rxDuMpol49EnNuJnvWhnvOgmeyds6JF9sNK//Gt/ffO/PXQ//fT//fS/vbU+/PM//O2+81Yv6RBmeCRnvWhm/Sjt9Bx+sZG/+ue0rmBxqlw8+Wj//ax//Sw/fCt0bd7x6t19uKc/ctQwMllmvOio+GP6rU3/+R2zaxfr4xCyKxYqYZB/PCO//aSyq5fsI5Dy69asIpG/uJ68bk4qdqExMFd/sM6/+Biq4Uw279S/ehqmXQo8+Bm//Nys5U83sVW/OZnnXcp9dZd/8lAzbxQ4qcx/8o0/9U/8c5A+95I/+VN8ttL/edR/+pS9N1M++JN/uBJ8M5A/dQ//8038KQi+Kcb/8gp/9Iw/9s3/987/+M//+lD/+lF/+hE/+hE/+U//+A7/9w3/9Mw/8kq/bEc/K4b+8En5rAm4rEl57ou47gq5r4y5L0w470w5r4y47gr57sv47El5bAm+MAm+rMd+6ka7LAcroJKvaSHo3E1vaOGrYFMtpRuuJdxrYBLvaOGo3E1vqWIsYZR5Kca/LAa7Joa8rEXuo9S5uTiroVQ6urrw6R82cy93NDCw6N56enqroVR6OjnvZhl66sW96AUzak+/LAVxYod08GvsIhV6Oflw6N52Mq4282+w6J36OblsohV2Mm5u4Mi+bEW2J0rsMpx8Z8V5aIUtIRDs4ZO6urrw6N62Mq4282+w6J46urstIZPs4VG3Z4V9qISt8FknO+eyahA+aQQzo4SoGsl3M+/xaN2286/3tHFxaBy18ezoGoiyowR+qkS0aIznuqYnfWioOKP0psr9qEO3ZoTuX4boW4mt41Ut41VoGsguX4X3JoU+KQP2ZUgpNqGnfajnvKfnPWjoeCNyqI47ZcP8qIQ6aET5ZwP5p0O66QT9KUR8JgMz50vpdmFnPWjnvKfnvKfnvKfnfWineybs8Jmz5Qm6Y0M7JYO7JYP6Y8L0pAftbxenuiWnfWjnvKfnvKf")!)
        var seen = [Bool](repeating: false, count: width * height)
        func yellow(_ x: Int, _ y: Int) -> Bool {
            let (r,g,b) = rgb(x,y)
            return r > 180 && g > 100 && Double(r) > Double(g)*1.05 && Double(g) > Double(b)*1.3
        }
        var found: [CGRect] = []
        for y in 0..<height {
            for x in 0..<width where !seen[y*width+x] && yellow(x,y) {
                var queue = [y*width+x], cursor = 0
                seen[y*width+x] = true
                var left=x, right=x, top=y, bottom=y
                while cursor < queue.count {
                    let p = queue[cursor]; cursor += 1
                    let px=p%width, py=p/width
                    left=min(left,px); right=max(right,px); top=min(top,py); bottom=max(bottom,py)
                    for (nx,ny) in [(px-1,py),(px+1,py),(px,py-1),(px,py+1)] where nx>=0 && nx<width && ny>=0 && ny<height {
                        let n=ny*width+nx
                        if !seen[n] && yellow(nx,ny) { seen[n]=true; queue.append(n) }
                    }
                }
                let w=right-left+1, h=bottom-top+1
                guard w >= 15 && h >= 15 && w <= 100 && h <= 100,
                      Double(w)/Double(h) > 0.8 && Double(w)/Double(h) < 1.2 else { continue }
                var error=0.0, count=0
                // Exclude outer background; compare interior color/teeth/eyes.
                for ty in 2..<14 { for tx in 2..<14 {
                    let (r,g,b)=rgb(left+Int((Double(tx)+0.5)*Double(w)/16),top+Int((Double(ty)+0.5)*Double(h)/16))
                    let i=(ty*16+tx)*3
                    error += Double(abs(r-Int(template[i]))+abs(g-Int(template[i+1]))+abs(b-Int(template[i+2]))) / 3
                    count += 1
                } }
                guard error/Double(count) < 24 else { continue }
                found.append(CGRect(x: left, y: top, width: w, height: h))
            }
        }
        return found
    }

    func masking(_ boxes: [CGRect]) -> CGImage? {
        var copy = bytes
        for box in boxes {
            let (r,g,b) = rgb(Int(box.minX)-3,Int(box.midY))
            for y in max(0,Int(box.minY)-1)..<min(height,Int(box.maxY)+1) {
                for x in max(0,Int(box.minX)-1)..<min(width,Int(box.maxX)+1) {
                    let i=(y*width+x)*4
                    copy[i]=UInt8(r); copy[i+1]=UInt8(g); copy[i+2]=UInt8(b)
                }
            }
        }
        return copy.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width*4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }
}
