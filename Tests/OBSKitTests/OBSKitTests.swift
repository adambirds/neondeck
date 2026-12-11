import Foundation
import Testing

@testable import OBSKit

@Suite struct AuthTests {
    @Test func responseMatchesProtocolFormula() {
        // Expected value computed independently with Python's hashlib.
        let r = OBSAuth.response(
            password: "supersecretpassword",
            salt: "lM1GncleQOaCu9lT1yeUZhFYnqhsLLP1G5lAGo3ixaI=",
            challenge: "+IxH4CnCiqpX1rM9scsNynZzbOe4KhDeYcTNS3PDaeY=")
        #expect(r == "1Ct943GAT+6YQUUX47Ia/ncufilbe6+oD6lY+5kaCu4=")
    }

    @Test func identifyIncludesAuthOnlyWhenAsked() throws {
        let open = OBSMessage.identify(hello: ["rpcVersion": 1], password: "x", subscriptions: .all)
        #expect(open["op"]?.int == 1)
        #expect(open["d"]?["authentication"] == nil)
        #expect(open["d"]?["eventSubscriptions"]?.int == 0x7FF)

        let hello: JSON = ["rpcVersion": 1, "authentication": ["salt": "s", "challenge": "c"]]
        let locked = OBSMessage.identify(hello: hello, password: "pw", subscriptions: [.all, .inputVolumeMeters])
        #expect(locked["d"]?["authentication"]?.string == OBSAuth.response(password: "pw", salt: "s", challenge: "c"))
        #expect(locked["d"]?["eventSubscriptions"]?.int == 0x7FF | 1 << 16)
    }
}

@Suite struct MessageTests {
    @Test func requestFrameCarriesTypeIDAndData() {
        let f = OBSMessage.request(type: "SetInputMute", id: "abc", data: ["inputName": "Mic", "inputMuted": true])
        #expect(f["op"]?.int == 6)
        #expect(f["d"]?["requestType"]?.string == "SetInputMute")
        #expect(f["d"]?["requestId"]?.string == "abc")
        #expect(f["d"]?["requestData"]?["inputMuted"]?.bool == true)
        #expect(OBSMessage.request(type: "GetVersion", id: "1", data: nil)["d"]?["requestData"] == nil)
    }

    @Test func successfulResponseReturnsData() throws {
        let d = try JSON.parse(
            #"{"requestType":"GetSceneList","requestId":"7","requestStatus":{"result":true,"code":100},"responseData":{"scenes":[]}}"#
        )
        let r = try #require(OBSMessage.response(d))
        #expect(r.id == "7")
        #expect(r.result == .success(["scenes": []]))
    }

    @Test func failedResponseCarriesCodeAndComment() throws {
        let d = try JSON.parse(
            #"{"requestType":"CreateInput","requestId":"8","requestStatus":{"result":false,"code":601,"comment":"exists"}}"#
        )
        let r = try #require(OBSMessage.response(d))
        #expect(r.result == .failure(.requestFailed(requestType: "CreateInput", code: 601, comment: "exists")))
    }

    @Test func emptySuccessIsEmptyObject() throws {
        let d = try JSON.parse(#"{"requestType":"X","requestId":"9","requestStatus":{"result":true,"code":100}}"#)
        #expect(OBSMessage.response(d)?.result == .success(.object([:])))
    }
}

@Suite struct JSONTests {
    @Test func integersStayIntegersWhenEncoded() throws {
        let j: JSON = ["window": .int(1405), "ratio": 0.5, "on": true]
        let text = try j.encodedString()
        #expect(text == #"{"on":true,"ratio":0.5,"window":1405}"#)
        #expect(try JSON.parse(text) == j)
    }

    @Test func numericAccessorsConvert() {
        #expect(JSON.double(3).int == 3)
        #expect(JSON.double(3.5).int == nil)
        #expect(JSON.int(2).double == 2)
        #expect(JSON.string("x").int == nil)
    }

    @Test func roundTripsCodable() throws {
        struct Point: Codable, Equatable { var x: Int; var label: String }
        let j = try JSON(encoding: Point(x: 4, label: "a"))
        #expect(j["x"]?.int == 4)
        #expect(try j.decode(as: Point.self) == Point(x: 4, label: "a"))
    }
}
