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

    func testCoachReplyCarriesSettings() throws {
        let reply = #"{"rid":"a","kind":"answer","headline":"Let's ease the deficit.","settings":{"kcal_offset":-300,"protein_g_per_kg":1.8,"deadline":"2027-03-31","reason":"Weight dropping too fast"}}"#
        let answer = try PromptFactory.decode(reply, as: AnswerResponse.self)
        XCTAssertEqual(answer.settings?.lines.count, 3)
        XCTAssertFalse(answer.settings!.isEmpty)
    }

    func testPlanImportDetection() {
        XCTAssertTrue(PromptFactory.looksLikePlanImport("here is my current plan", hasDocument: true))
        XCTAssertTrue(PromptFactory.looksLikePlanImport("", hasDocument: true))
        XCTAssertTrue(PromptFactory.looksLikePlanImport("use this plan: Day 1 squat 3x8\nbench 3x10\nrow 3x10", hasDocument: false))
        XCTAssertFalse(PromptFactory.looksLikePlanImport("how was my sleep this week?", hasDocument: false))
        XCTAssertFalse(PromptFactory.looksLikePlanImport("what do you think of my plan", hasDocument: false))
    }

    func testExerciseLibraryMatches() {
        XCTAssertGreaterThan(ExerciseLibrary.entries.count, 800)
        XCTAssertEqual(ExerciseLibrary.match("Goblet squat")?.name, "Goblet Squat")
        XCTAssertEqual(ExerciseLibrary.match("DB bench press")?.name, "Dumbbell Bench Press")
        XCTAssertEqual(ExerciseLibrary.match("Romanian deadlifts")?.name, "Romanian Deadlift")
        XCTAssertNotNil(ExerciseLibrary.match("Overhead press"))
        XCTAssertNil(ExerciseLibrary.match("Zorbing"))
        XCTAssertEqual(ExerciseLibrary.match("Plank")?.imageURLs.count, 2)
    }

    func testCoachReplyCarriesPlanEdits() throws {
        let reply = #"{"rid":"a","kind":"answer","headline":"Let's drop the third squat set.","points":["Rest to ready drifted +38%"],"plan_edits":[{"op":"remove-set","week":1,"weekday":2,"exercise":"Goblet squat","set_index":3,"reason":"drift"}],"plan_note":"One fewer squat set on Tuesday"}"#
        let answer = try PromptFactory.decode(reply, as: AnswerResponse.self)
        XCTAssertEqual(answer.plan_edits?.count, 1)
        XCTAssertEqual(answer.plan_note, "One fewer squat set on Tuesday")
        let plain = try PromptFactory.decode(#"{"rid":"a","kind":"answer","headline":"Fine."}"#, as: AnswerResponse.self)
        XCTAssertNil(plain.plan_edits)
    }

    func testPlanDecoderToleratesVariations() throws {
        let loose = #"{"rid":"x","kind":"plan","name":"P","goal":"g","weeks":[[{"day":"Monday","title":"Push","exercises":[{"name":"Press","sets":[{"reps":10}]}]},{"weekday":"3","focus":"Pull","movements":[{"name":"Row","sets":[{"seconds":40}]}]}]]}"#
        let plan = try PromptFactory.decode(loose, as: PlanResponse.self)
        XCTAssertEqual(plan.weeks.count, 1)
        XCTAssertEqual(plan.weeks[0].days.map(\.weekday), [1, 3])
        XCTAssertEqual(plan.weeks[0].days[1].exercises.first?.sets.first?.label, "40s")
        let topLevel = #"{"rid":"x","kind":"plan","name":"P","goal":"g","days":[{"weekday":2,"focus":"Legs","exercises":[]}]}"#
        XCTAssertEqual(try PromptFactory.decode(topLevel, as: PlanResponse.self).weeks[0].days[0].focus, "Legs")
        XCTAssertThrowsError(try PromptFactory.decode(#"{"rid":"x","kind":"plan","name":"P","goal":"g"}"#, as: PlanResponse.self))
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

final class PlanEditorTests: XCTestCase {
    func testEditsApplyAndUnmatchedAreSkipped() throws {
        let bundle = Bundle(for: PlanEditorTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "plan.schema", withExtension: "json", subdirectory: "contracts") ?? bundle.url(forResource: "plan.schema", withExtension: "json"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let example = try XCTUnwrap((object["examples"] as? [Any])?.first)
        let plan = try JSONDecoder().decode(PlanResponse.self, from: JSONSerialization.data(withJSONObject: example))
        let edits = [
            PlanAdjustResponse.Edit(op: "remove-set", week: 1, weekday: 2, exercise: "Goblet squat", set_index: 3, value: nil, reason: "drift"),
            PlanAdjustResponse.Edit(op: "set-rest", week: 1, weekday: 2, exercise: "Goblet squat", set_index: nil, value: .number(120), reason: nil),
            PlanAdjustResponse.Edit(op: "set-reps", week: 1, weekday: 1, exercise: "Overhead press", set_index: nil, value: .number(8), reason: nil),
            PlanAdjustResponse.Edit(op: "add-exercise", week: 1, weekday: 1, exercise: nil, set_index: nil, value: .object(["name": .string("Plank"), "sets": .array([.object(["reps": .number(1), "rest_s": .number(60)])])]), reason: nil),
            PlanAdjustResponse.Edit(op: "set-reps", week: 1, weekday: 5, exercise: "Nothing", set_index: nil, value: .number(8), reason: nil),
        ]
        let outcome = PlanEditor.apply(edits, to: plan)
        XCTAssertEqual(outcome.applied.count, 4)
        XCTAssertEqual(outcome.skipped.count, 1)
        let squat = outcome.plan.weeks[0].days[1].exercises[0]
        XCTAssertEqual(squat.sets.count, 2)
        XCTAssertEqual(squat.sets[0].rest_s, 120)
        XCTAssertEqual(outcome.plan.weeks[0].days[0].exercises[1].sets.map { $0.reps ?? 0 }, [8, 8, 8])
        let timed = try JSONDecoder().decode(PlanResponse.SetSpec.self, from: Data(#"{"seconds":45,"rest_s":30}"#.utf8))
        XCTAssertEqual(timed.label, "45s")
        XCTAssertEqual(outcome.plan.weeks[0].days[0].exercises.last?.name, "Plank")
        XCTAssertEqual(plan.weeks[0].days[1].exercises[0].sets.count, 3, "original untouched")
    }
}
