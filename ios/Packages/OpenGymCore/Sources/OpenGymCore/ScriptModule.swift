// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import JavaScriptCore

/// Isolated instance of a bundled engine. Callers own the context lifetime.
final class ScriptModule {
    struct Failure: Error, CustomStringConvertible { let description: String }
    private let context: JSContext

    init(resource: String) throws {
        guard let js = JSContext(), let url = Bundle.module.url(forResource: resource, withExtension: "js") else {
            throw Failure(description: "Missing script resource or JavaScript context: " + resource)
        }
        context = js
        js.evaluateScript(try String(contentsOf: url, encoding: .utf8), withSourceURL: url)
        try checkException()
    }

    private func checkException() throws {
        if let exception = context.exception {
            let message = exception.toString() ?? "Unknown JavaScript exception"
            context.exception = nil
            throw Failure(description: message)
        }
    }

    func call(_ function: String, _ arguments: [JSONValue]) throws -> JSONValue {
        guard let fn = context.objectForKeyedSubscript(function), !fn.isUndefined else {
            throw Failure(description: "Missing script function: " + function)
        }
        let data = try JSONEncoder().encode(arguments)
        let values = try JSONSerialization.jsonObject(with: data) as? [Any] ?? []
        let result = fn.call(withArguments: values)
        try checkException()
        guard let result, !result.isUndefined, !result.isNull else { return .null }
        let json = context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [result])
        try checkException()
        guard let string = json?.toString() else { throw Failure(description: "Invalid JSON returned by " + function) }
        return try JSONDecoder().decode(JSONValue.self, from: Data(string.utf8))
    }
}
