// Run:  node scripts/goal_alerts.test.mjs
import assert from "node:assert/strict";
import {
  isOn, goalFixtures, activeGoalFixtures, parseEvents, matchFixtures,
  decide, buildGoalMessage, tokens,
} from "./goal_alerts_logic.mjs";

const MIN = 60000;
const KICK = Date.parse("2026-12-03T21:00:00+01:00");

// flag parsing
assert.equal(isOn(true), true);
assert.equal(isOn("true"), true);
assert.equal(isOn("yes"), true);
assert.equal(isOn(false), false);
assert.equal(isOn(undefined), false);
assert.equal(isOn("false"), false);

const fx = goalFixtures([
  { id: "3", home: "Tottenham Hotspur", away: "Fulham", league: "Premier League - England", kickoff: "2026-12-03T21:00:00+01:00", duration: 130, goalPush: true },
  { id: "2", home: "Real Jaen", away: "Valencia", kickoff: "2026-12-03T21:00:00+01:00" },
]);
assert.equal(fx.length, 2);
assert.equal(fx[0].goalPush, true);
assert.equal(fx[1].goalPush, true); // missing goalPush and URL still receive alerts
assert.equal(fx.every((f) => f.goalPush), true);

// Every valid fixture (including one without manual stream URLs) is active
// inside the match window.
assert.equal(activeGoalFixtures(fx, KICK - 20 * MIN).length, 0);
assert.equal(activeGoalFixtures(fx, KICK - 10 * MIN).length, 2);
assert.equal(activeGoalFixtures(fx, KICK + 100 * MIN).length, 2);
assert.equal(activeGoalFixtures(fx, KICK + 200 * MIN).length, 0);

// ESPN parsing + matching (home/away flipped in the feed)
const espn = {
  events: [{
    date: "2026-12-03T20:00Z",
    competitions: [{
      status: { displayClock: "67'", type: { state: "in", name: "STATUS_SECOND_HALF", shortDetail: "67'" } },
      competitors: [
        { homeAway: "home", score: "1", team: { id: "1", displayName: "Fulham" } },
        { homeAway: "away", score: "2", team: { id: "2", displayName: "Tottenham Hotspur", shortDisplayName: "Spurs" } },
      ],
      details: [
        { scoringPlay: true, type: { text: "Goal" }, clock: { displayValue: "12'" }, team: { id: "1" }, athletesInvolved: [{ displayName: "Raul Jimenez" }] },
        { scoringPlay: true, type: { text: "Goal - Header" }, clock: { displayValue: "67'" }, team: { id: "2" }, athletesInvolved: [{ displayName: "Son Heung-min" }] },
        { scoringPlay: false, type: { text: "Yellow Card" }, clock: { displayValue: "30'" } },
      ],
    }],
  }, {
    date: "2026-12-03T20:00Z",
    competitions: [{ status: { type: { state: "pre", name: "STATUS_SCHEDULED" } }, competitors: [] }],
  }],
};
const events = parseEvents(espn);
assert.equal(events.length, 1);
const found = matchFixtures(fx, events);
assert.deepEqual([found["3"].home, found["3"].away], [2, 1]); // flipped back to fixture order
assert.equal(found["3"].live, true);
assert.equal(found["3"].plays.length, 2);
assert.equal(found["2"], undefined);

assert.deepEqual(tokens("Spurs"), ["tottenham"]);

// goal decisions
assert.deepEqual(decide({ home: 0, away: 0 }, { home: 1, away: 0 }, 30 * MIN).announce, { homeGoals: 1, awayGoals: 0 });
assert.equal(decide({ home: 1, away: 0 }, { home: 1, away: 0 }, 40 * MIN).announce, null);
assert.deepEqual(decide({ home: 1, away: 0 }, { home: 2, away: 1 }, 60 * MIN).announce, { homeGoals: 1, awayGoals: 1 });
assert.equal(decide({ home: 2, away: 1 }, { home: 1, away: 1 }, 70 * MIN).announce, null);       // disallowed goal
assert.deepEqual(decide({ home: 1, away: 1 }, { home: 2, away: 1 }, 75 * MIN).announce, { homeGoals: 1, awayGoals: 0 }); // re-scored
assert.deepEqual(decide(null, { home: 1, away: 0 }, 5 * MIN).announce, { homeGoals: 1, awayGoals: 0 }); // early goal, never seen
assert.equal(decide(null, { home: 2, away: 1 }, 60 * MIN).announce, null);                        // flag turned on mid-match
assert.equal(decide(null, { home: 0, away: 0 }, 1 * MIN).announce, null);

// message
const m = buildGoalMessage(fx[0], found["3"], { homeGoals: 1, awayGoals: 0 });
assert.equal(m.topic, "goals");
assert.equal(m.notification.title, "⚽ GOAL! Tottenham Hotspur");
assert.equal(m.notification.body, "Tottenham Hotspur 2 - 1 Fulham • Son Heung-min 67'");
assert.equal(m.data.type, "kickoff");
assert.equal(m.data.home, "Tottenham Hotspur");
assert.equal(m.data.kickoffMs, String(KICK));
assert.equal(m.android.notification.channelId, "kickoff");
for (const v of Object.values(m.data)) assert.equal(typeof v, "string");

const two = buildGoalMessage(fx[0], { ...found["3"], plays: [] , clock: "70'" }, { homeGoals: 1, awayGoals: 1 });
assert.equal(two.notification.title, "⚽ Goals!");
assert.equal(two.notification.body, "Tottenham Hotspur 2 - 1 Fulham • 70'");

console.log("goal_alerts tests passed");
