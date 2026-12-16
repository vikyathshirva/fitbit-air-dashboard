import XCTest
@testable import Pulse

final class CompanionTests: XCTestCase {
    private func contract(_ name: String) throws -> [String: Any] {
        let bundle = Bundle(for: CompanionTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: name + ".schema", withExtension: "json", subdirectory: "contracts")
                                ?? bundle.url(forResource: name + ".schema", withExtension: "json"))
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func examples<T: Decodable>(_ name: String, as type: T.Type) throws -> [T] {
        let list = try XCTUnwrap(try contract(name)["examples"] as? [Any])
        return try list.map { try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: $0)) }
    }

    func testEveryContractExampleDecodes() throws {
        let food = try examples("food-log", as: FoodLogResponse.self)
        XCTAssertEqual(food.first?.items.count, 2)
        XCTAssertEqual(food.first?.items.first?.confidence, .medium)
        let plan = try examples("plan", as: PlanResponse.self)
        XCTAssertEqual(plan.first?.weeks.first?.days.count, 2)
        let adjust = try examples("plan-adjust", as: PlanAdjustResponse.self)
        XCTAssertEqual(adjust.first?.edits.count, 2)
        XCTAssertEqual(adjust.first?.edits.last?.value, .number(120))
        let answers = try examples("answer", as: AnswerResponse.self)
        XCTAssertEqual(answers.map(\.kind), ["answer", "medical-referral"])
    }

    func testReplyParsingToleratesFencesAndProse() throws {
        let reply = "Sure! Here you go:\n```json\n{\"rid\":\"ab\",\"kind\":\"food-log\",\"items\":[]}\n```\nAnything else?"
        let parsed = try PromptFactory.decode(reply, as: FoodLogResponse.self)
        XCTAssertEqual(parsed.rid, "ab")
        XCTAssertThrowsError(try PromptFactory.decode("no json here", as: FoodLogResponse.self))
        XCTAssertThrowsError(try PromptFactory.decode("{\"rid\":\"x\",\"kind\":\"food-log\"}", as: FoodLogResponse.self)) { error in
            XCTAssertTrue(error.localizedDescription.contains("items"))
        }
    }

    func testBounds() {
        var item = FoodLogResponse.Item(name: "Apple", portion: "1", portion_g: 180, kcal: 95, protein_g: 0.5, carbs_g: 25, fat_g: 0.3, confidence: .high)
        XCTAssertFalse(item.needsCheck)
        item.kcal = 4000
        XCTAssertTrue(item.needsCheck)
        item.kcal = 95
        item.protein_g = 300
        XCTAssertTrue(item.needsCheck)
    }

    func testClassifier() {
        XCTAssertEqual(PromptFactory.classify("had two eggs and toast"), .food)
        XCTAssertEqual(PromptFactory.classify("Is a 500 kcal deficit ok for me?"), .question)
        XCTAssertEqual(PromptFactory.classify("what dose of ibuprofen for knee pain"), .other)
    }

    func testFoodPromptFitsTheShortcut() {
        let intake = FoodStore.DayBalance(intake: 820, protein: 44, carbs: 100, fat: 30, restingSoFar: 900, sessionKcal: 200, burned: 1100, target: 2200, remaining: 1380, balance: -280, proteinTarget: 125)
        let context = CompanionContext(profile: ProfileExtra(kg: 78), intake: intake, gtg: nil, sleep: nil, load: nil, sessions: [], plan: nil, routine: nil,
                                       recentTurns: ["user: had eggs", "assistant: logged eggs 150 kcal"], localTime: "Tue 13:10")
        XCTAssertLessThan(context.json().utf8.count, 2048)
        let prompt = PromptFactory.foodPrompt(rid: "abcd1234", context: context, text: "chicken shawarma wrap and a mango lassi", attachmentText: String(repeating: "x", count: 10_000))
        XCTAssertLessThanOrEqual(prompt.utf8.count, PromptFactory.maxBytes)
        XCTAssertTrue(prompt.contains("\"rid\""))
        XCTAssertTrue(prompt.contains("[truncated]"))
    }

    func testBalanceFormula() {
        var profile = ProfileExtra(kg: 80, age: 30, sex: "male", heightCm: 180)
        XCTAssertEqual(profile.bmr!, 10 * 80 + 6.25 * 180 - 150 + 5, accuracy: 0.01)
        profile.activityFactor = 1.4
        profile.goalOffset = -500
        XCTAssertEqual(profile.kcalTarget!, profile.bmr! * 1.4 - 500, accuracy: 0.01)
        XCTAssertEqual(profile.proteinTarget!, 128, accuracy: 0.01)
    }

    @MainActor
    func testStoreLogsAndSums() throws {
        let store = FoodStore(inMemory: true)
        let example = try XCTUnwrap(examples("food-log", as: FoodLogResponse.self).first)
        let meal = store.log(example, sourceText: "test", attachmentNote: nil, provider: "fake")
        XCTAssertEqual(meal.items.count, 2)
        XCTAssertEqual(store.balance().intake, 870, accuracy: 0.01)
        store.delete(meal)
        XCTAssertEqual(store.meals().count, 0)
    }
}
