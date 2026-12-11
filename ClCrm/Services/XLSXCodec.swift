import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import Compression

// Only handles the bounded ZIP subset used by .xlsx. Never extracts to a filesystem.
enum CRMZip {
    static func crc(_ data:Data)->UInt32 {
        var x=UInt32.max
        for b in data {
            x ^= UInt32(b)
            for _ in 0..<8 { x=(x>>1) ^ (x & 1 == 1 ? 0xedb88320:0) }
        }
        return x ^ UInt32.max
    }
    static func append(_ v:UInt32,to d:inout Data,width:Int) {
        for i in 0..<width {d.append(UInt8(truncatingIfNeeded:v>>(i*8)))}
    }
    static func read(_ d:Data,_ i:Int,_ width:Int)throws->Int{
        guard i>=0,width>0,i<=d.count-width else{throw CRMError("Excel 档案结构截断。")}
        return (0..<width).reduce(0){$0 | (Int(d[i+$1]) << (8*$1))}
    }
    static func store(_ files:[(String,Data)])->Data{
        var out=Data(),central=Data()
        func a(_ v:Int,_ n:Int=2){append(UInt32(v),to:&out,width:n)}
        func c(_ v:Int,_ n:Int=2){append(UInt32(v),to:&central,width:n)}
        for (name,item) in files {
            let path=Data(name.utf8), offset=out.count, checksum=Int(crc(item))
            a(0x04034b50,4);a(20);a(0x800);a(0);a(0);a(33);a(checksum,4);a(item.count,4);a(item.count,4);a(path.count);a(0)
            out.append(path);out.append(item)
            c(0x02014b50,4);c(20);c(20);c(0x800);c(0);c(0);c(33);c(checksum,4);c(item.count,4);c(item.count,4)
            c(path.count);c(0);c(0);c(0);c(0);c(0,4);c(offset,4);central.append(path)
        }
        let offset=out.count;out.append(central)
        a(0x06054b50,4);a(0);a(0);a(files.count);a(files.count);a(central.count,4);a(offset,4);a(0)
        return out
    }
    static func parts(_ d:Data)throws->[String:Data]{
        let limit = 10 * 1024 * 1024
        guard (22...limit).contains(d.count) else{throw CRMError("文件大小不受支持。")}
        var at=d.count-22
        let start=max(0,at-65535)
        while at>start {
            if try read(d,at,4)==0x06054b50,try read(d,at+20,2)==d.count-at-22{break}
            at-=1
        }
        guard try read(d,at,4)==0x06054b50,try read(d,at+20,2)==d.count-at-22, try read(d,at+4,2)==0,try read(d,at+6,2)==0,
              try read(d,at+8,2)==read(d,at+10,2) else{throw CRMError("不是受支持的单卷 .xlsx 文件。")}
        let count=try read(d,at+10,2)
        let length=try read(d,at+12,4)
        var cursor=try read(d,at+16,4)
        guard count<=1_200,cursor+length==at else{throw CRMError("不支持 ZIP64、多卷或复杂 Excel 档案。")}
        var result=[String:Data](),total=0, seen = Set<String>()
        for _ in 0..<count{
            guard try read(d,cursor,4)==0x02014b50 else{throw CRMError("Excel 文件目录损坏。")}
            let flags=try read(d,cursor+8,2),method=try read(d,cursor+10,2),check=try read(d,cursor+16,4)
            let packed=try read(d,cursor+20,4),size=try read(d,cursor+24,4),nameLength=try read(d,cursor+28,2)
            let extra=try read(d,cursor+30,2),comment=try read(d,cursor+32,2),entry=try read(d,cursor+42,4)
            guard (0...320).contains(nameLength),cursor+46+nameLength+extra+comment<=at,
                  cursor+46+nameLength<=d.count else{throw CRMError("Excel 加密、文件名过长或目录无效。")}
            let path=String(data:d.subdata(in:(cursor+46)..<(cursor+46+nameLength)),encoding:.utf8)
            cursor+=46+nameLength+extra+comment
            guard let path,!path.hasPrefix("/"),!path.split(separator:"/").contains(".."),!path.contains("\\") else { throw CRMError("Excel 包路径不受支持。") }
            guard flags&1==0,size<=60 * 1024 * 1024,total+size<=60 * 1024 * 1024 else { throw CRMError("Excel 解压超限或加密文件。") }
            total+=size
            guard seen.insert(path).inserted else { throw CRMError("档案包含同名文件。") }
            let wanted = (path.hasSuffix(".xml") || path.hasSuffix(".rels")) && (path.hasPrefix("xl/") || path=="[Content_Types].xml")
            if !wanted { continue }
            guard try read(d,entry,4)==0x04034b50,try read(d,entry+8,2)==method else { throw CRMError("Excel 文件目录损坏。") }
            let n=try read(d,entry+26,2),x=try read(d,entry+28,2),off=entry+30+n+x
            guard off<=d.count,packed<=d.count-off else{throw CRMError("Excel 压缩内容无效。")}
            let bytes=d.subdata(in:off..<(off+packed))
            let raw:Data
            if method==0 {raw=bytes}
            else if method==8 {raw=try inflateRaw(bytes,size)}
            else{throw CRMError("Excel 压缩算法不受支持。")}
            guard raw.count==size,Int(crc(raw))==check else{throw CRMError("Excel 文件校验失败。")}
            result[path]=raw
        }
        return result
    }
    private static func inflateRaw(_ bytes:Data,_ size:Int)throws->Data {
        if size==0 {return Data()}
        guard !bytes.isEmpty,size<=60 * 1024 * 1024 else{throw CRMError("Excel 压缩数据为空或超过上限。")}
        var out=Data(repeating:0,count:size)
        let n=out.withUnsafeMutableBytes{ (dest:UnsafeMutableRawBufferPointer) in
            bytes.withUnsafeBytes{(src:UnsafeRawBufferPointer) in
                compression_decode_buffer(dest.bindMemory(to:UInt8.self).baseAddress!,size,
                                          src.bindMemory(to:UInt8.self).baseAddress!,bytes.count,nil,COMPRESSION_ZLIB)
            }
        }
        guard n==size else{throw CRMError("Excel 压缩数据无法解码。")}
        return out
    }
}

private class SimpleXML:NSObject,XMLParserDelegate{
    var message:String?
    func parser(_ parser:XMLParser,didStartElement e:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]){}
    func parser(_ parser:XMLParser,foundCharacters string:String){}
    func parser(_ parser:XMLParser,didEndElement e:String,namespaceURI:String?,qualifiedName:String?){}
    func decode(_ d:Data)throws{
        guard let s=String(data:d,encoding:.utf8),!s.localizedCaseInsensitiveContains("<!doctype"),!s.localizedCaseInsensitiveContains("<!entity") else{throw CRMError("Excel XML 编码、DTD 或实体不受支持。")}
        let p=XMLParser(data:d);p.delegate=self;p.shouldResolveExternalEntities=false
        guard p.parse(),message==nil else{throw CRMError(message ?? "Excel XML 无效。")}
    }
}
private final class WorkbookProperties:SimpleXML{
    var first:String?
    var sheets: [(String, String)] = []
    var date1904=false
    var relations=[String:String]()
    override func parser(_ parser:XMLParser,didStartElement e:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]){
        if e=="workbookPr" {date1904=["1","true"].contains(attributes["date1904"] ?? "")}
        else if e=="sheet", let id = attributes["r:id"], let name = attributes["name"] {
            if first == nil { first = id }; sheets.append((name,id))
        }
        else if e=="Relationship",let id=attributes["Id"],let dest=attributes["Target"],attributes["TargetMode"] != "External" {
            relations[id]=dest
        }
    }
}
private final class StringWords:SimpleXML{
    var active=false, text=false
    var current="",all=[String]()
    override func parser(_ parser:XMLParser,didStartElement e:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]){
        if e=="si" {active=true;current=""}
        if e=="t",active {text=true}
    }
    override func parser(_ parser:XMLParser,foundCharacters string:String){if text{current+=string;if current.utf16.count>20000 {message="共享文本超限";parser.abortParsing()}}}
    override func parser(_ parser:XMLParser,didEndElement e:String,namespaceURI:String?,qualifiedName:String?){
        if e=="t"{text=false}
        if e=="si"{active=false;if current.utf16.count>20000 || all.count>1000000 {message="共享文本超限";parser.abortParsing();return};all.append(current)}
    }
}
private final class SheetRows:SimpleXML{
    var data=[[String]](), row=[String](), content=""
    var capture=false,cell=false,hasFormula=false,type="",column=0
    var rowNumber=0
    let words:[String]
    init(_ words:[String]){self.words=words}
    override func parser(_ parser:XMLParser,didStartElement e:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]){
        if e=="row"{row=[];rowNumber=Int(attributes["r"] ?? "") ?? data.count+1}
        if e=="c" {
            var i=0
            for scalar in (attributes["r"] ?? "").unicodeScalars {
                if (65...90).contains(scalar.value),i<1000 {i=i*26+Int(scalar.value)-64}
                else{break}
            }
            guard (1...100).contains(i) else{message="Excel 仅支持前 100 列。";parser.abortParsing();return}
            column=i-1;cell=true;hasFormula=false;content="";type=attributes["t"] ?? ""
        }
        if cell && (e=="v" || e=="t"){capture=true}
        if cell && e=="f"{hasFormula=true}
    }
    override func parser(_ parser:XMLParser,foundCharacters s:String){if capture {content+=s;if content.utf16.count>20000 {message="单元格超过20000字符";parser.abortParsing()}}}
    override func parser(_ parser:XMLParser,didEndElement e:String,namespaceURI:String?,qualifiedName:String?){
        if e=="v" || e=="t"{capture=false}
        if e=="c" && cell{
            cell=false
            while row.count<=column {row.append("")}
            if hasFormula{message="不支持公式单元格，请先转换为文本";parser.abortParsing();return}
            else if type=="s"{guard let index=Int(content),words.indices.contains(index) else {message="共享文本索引无效";parser.abortParsing();return};row[column]=words[index]}
            else {row[column]=content}
        }
        if e=="row" && !row.allSatisfy(\.isEmpty){
            guard rowNumber>data.count,rowNumber<=10_001 else{message="Excel 行号无效或超过 10,001 行。";parser.abortParsing();return}
            while data.count<rowNumber-1 { data.append([]) }
            data.append(row)
        }
    }
}
struct XLSXCodec {
    static func parse(_ bytes:Data)throws->([[String]],Bool){
        let result = try readSheets(bytes)
        guard let first = result.sheets.first, !first.1.isEmpty else { throw CRMError("未找到第一张工作表。") }
        return (Array(first.1.drop(while:\.isEmpty)), result.date1904)
    }
    static func readSheets(_ bytes: Data) throws -> (sheets: [(String, [[String]])], date1904: Bool, failures: [String]) {
        let parts=try CRMZip.parts(bytes)
        guard let core=parts["xl/workbook.xml"],let relations=parts["xl/_rels/workbook.xml.rels"] else{throw CRMError("Excel 缺少工作簿目录。")}
        let props=WorkbookProperties();try props.decode(core);try props.decode(relations)
        let words=StringWords()
        if let strings=parts["xl/sharedStrings.xml"]{try words.decode(strings)}
        var sheets: [(String, [[String]])] = [], failures: [String] = []
        guard props.sheets.count <= 21, Set(props.sheets.map { $0.0 }).count == props.sheets.count else { throw CRMError("工作表超过21张或名称重复") }
        for (name, id) in props.sheets {
            guard let path=props.relations[id],!path.split(separator:"/").contains("..") else { failures.append(name); continue }
            let full=path.hasPrefix("/") ? String(path.dropFirst()):"xl/"+path
            guard full.hasPrefix("xl/worksheets/"),let data=parts[full] else { failures.append(name); continue }
            do { let reader=SheetRows(words.all);try reader.decode(data);sheets.append((name,reader.data)) }
            catch { failures.append(name) }
        }
        return (sheets,props.date1904,failures)
    }
}
