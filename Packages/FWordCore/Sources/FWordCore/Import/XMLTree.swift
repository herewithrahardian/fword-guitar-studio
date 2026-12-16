import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A small read-only XML element tree built with `XMLParser`. External entities and DTDs are
/// never loaded, so a sheet file cannot make the parser read other files or the network.
final class XNode {
    let name: String
    let attributes: [String: String]
    var children: [XNode] = []
    var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    func child(_ name: String) -> XNode? { children.first { $0.name == name } }
    func all(_ name: String) -> [XNode] { children.filter { $0.name == name } }
    func has(_ name: String) -> Bool { children.contains { $0.name == name } }
    /// Trimmed text of a direct child.
    func value(_ name: String) -> String? {
        guard let c = child(name) else { return nil }
        return c.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func int(_ name: String) -> Int? { value(name).flatMap { Int($0) ?? Double($0).map { Int($0.rounded()) } } }
    func double(_ name: String) -> Double? { value(name).flatMap(Double.init) }
    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Depth-first search for descendants with a name.
    func descendants(_ name: String) -> [XNode] {
        var out: [XNode] = []
        for c in children {
            if c.name == name { out.append(c) }
            out += c.descendants(name)
        }
        return out
    }
}

enum XMLTree {
    static func parse(_ data: Data) throws -> XNode {
        let delegate = Builder()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse(), parser.parserError == nil, delegate.stack.isEmpty, let root = delegate.root else {
            let reason = parser.parserError.map { " (\($0.localizedDescription))" } ?? ""
            throw SheetImportError.malformed("The file is not well-formed XML\(reason).")
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var stack: [XNode] = []
        var root: XNode?

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let e = XNode(name: elementName, attributes: attributeDict)
            if let parent = stack.last { parent.children.append(e) } else if root == nil { root = e }
            stack.append(e)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let s = String(data: CDATABlock, encoding: .utf8) { stack.last?.text += s }
        }
    }
}
