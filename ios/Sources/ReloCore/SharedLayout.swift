import Foundation
import ReloRustInternal

/// Typed shared geometry behind the existing native API.
enum SharedLayout {
    private static let styleLock=NSLock()
    nonisolated(unsafe) private static var styles:[Data:LayoutStyle]=[:]
    nonisolated(unsafe) private static var styleBytes=0
    static func accepts(_ token:String) -> Bool {acceptsLayoutToken(token:token)}
    static func layout(items: [FlexLayout.Item], config c: FlexLayout.Config, measure: (Int, Double) -> Double) -> FlexLayout.Result {
        func align(_ value: FlexAlign) -> SharedFlexAlign {switch value {case .start:.start;case .center:.center;case .end:.end;case .stretch:.stretch}}
        func justify(_ value: FlexJustify) -> SharedFlexJustify {switch value {case .start:.start;case .center:.center;case .end:.end;case .between:.between;case .around:.around;case .evenly:.evenly}}
        let config=SharedFlexConfig(mainLimit:c.mainLimit,exactMain:c.exactMain,crossLimit:c.crossLimit,exactCross:c.exactCross,wrap:c.wrap,mainGap:c.mainGap,crossGap:c.crossGap,align:align(c.align),justify:justify(c.justify),content:justify(c.content),stretchLines:c.stretchLines,reverseMain:c.reverseMain,reverseCross:c.reverseCross)
        let input=items.map {SharedFlexItem(basis:$0.basis,grow:$0.grow,shrink:$0.shrink,minMain:$0.minMain,maxMain:$0.maxMain == .infinity ? nil:$0.maxMain,align:$0.align.map(align))}
        let measured=try! rustCall {try prepareFlexLayout(items:input,config:config)}
        let cross=measured.mainSizes.enumerated().map {measure($0.offset,$0.element)}
        let result=try! rustCall {try measured.continuation.finish(crossSizes:cross)}
        return .init(mainSize:result.mainSize,crossSize:result.crossSize,boxes:result.boxes.map {.init(main:$0.main,cross:$0.cross,mainSize:$0.mainSize,crossSize:$0.crossSize)})
    }
    static func style(_ classes:String) -> LayoutStyle {
        let key=Data(classes.utf8)
        styleLock.lock();defer {styleLock.unlock()}
        if let cached=styles[key] {return cached}
        let value=try! StrictJSON.decode(Data(rustCall {try parseLayoutStyle(classes:classes)}.utf8)).object!
        func length(_ name:String) -> LayoutLength? {guard let v=value[name]?.object else {return nil};if let n=v["fixed"]?.number {return .fixed(n)};return .fraction(v["fraction"]!.number!)}
        func align(_ name:String) -> FlexAlign? {guard let raw=value[name]?.string else {return nil};return ["start":.start,"center":.center,"end":.end,"stretch":.stretch][raw]}
        func justify(_ name:String) -> FlexJustify { ["start":.start,"center":.center,"end":.end,"between":.between,"around":.around,"evenly":.evenly][value[name]!.string!]! }
        var s=LayoutStyle();s.horizontal=value["horizontal"]?.bool;s.reverse=value["reverse"]!.bool!;s.wrap=value["wrap"]!.bool!;s.wrapReverse=value["wrapReverse"]!.bool!
        s.grow=value["grow"]!.number!;s.shrink=value["shrink"]!.number!;s.basis=length("basis");s.width=length("width");s.height=length("height");s.minWidth=length("minWidth");s.minHeight=length("minHeight");s.maxWidth=length("maxWidth");s.maxHeight=length("maxHeight")
        s.gapX=value["gapX"]!.number!;s.gapY=value["gapY"]!.number!;s.align=align("align")!;s.alignSelf=align("self");s.justify=justify("justify");s.content=justify("content");s.stretchLines=value["stretchLines"]!.bool!
        let bytes=key.count+512
        if styles.count>=64 || styleBytes+bytes>524288 {styles.removeAll();styleBytes=0}
        if bytes<=524288 {styles[key]=s;styleBytes+=bytes}
        return s
    }
}
