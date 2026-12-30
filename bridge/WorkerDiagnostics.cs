using System;
using System.IO;
using System.Reflection;
using System.Collections;
using System.Collections.Generic;
using System.Text;
using UnityEngine;
using AutoCat.Diagnostics;

namespace AutocatBridge {
public sealed partial class Worker {
    DiagnosticLog diagnostics = new DiagnosticLog("game");
    string diagnosticFolder, diagnosticSession = "";
    float diagnosticAt, traceAt;
    int diagnosticEmotes, diagnosticPolls, giftRequestId;
    int lastReadiness = -1;
    string lastDiagnosticProblem = "";
    bool diagnosticThrottled;
#if AUTOCAT_MAC
    long diagnosticTaps;
#endif

    void DiagnosticStartup() {
        Diag.Current = diagnostics;
        diagnostics.Write(LogLevel.Info, "Runtime", "initialized",
            "runtime=" + Assembly.GetExecutingAssembly().GetName().Name.Replace("autocat.runtime.", "") +
            " source=Assembly-CSharp; update=per-frame; statePollMs=100");
    }

    void ConfigureDiagnostics(string id, int level, string folderToken) {
        if (!DiagnosticLog.ValidSession(id) || level < 0 || level > 4)
            throw new ArgumentException("Invalid diagnostic configuration");
        string folder;
        try {
            folder = Encoding.UTF8.GetString(Convert.FromBase64String(folderToken));
        } catch (Exception e) {
            throw new ArgumentException("Invalid diagnostic folder", e);
        }
        if (folder.Length == 0 || folder.IndexOf('\0') >= 0 || !Path.IsPathRooted(folder))
            throw new ArgumentException("Invalid diagnostic folder");
        folder = Path.GetFullPath(folder);
        if (diagnosticSession != "" && diagnosticSession != id) {
            diagnostics.Write(LogLevel.Info, "Session", "handoff", "New external diagnostic session");
            diagnostics.Dispose();
            diagnostics = new DiagnosticLog("game");
            Diag.Current = diagnostics;
        }
        diagnosticFolder = folder;
        diagnostics.Configure(diagnosticFolder, id, (LogLevel)level);
        diagnosticSession = id;
        Diag.Level = (LogLevel)level;
        diagnostics.Values(LogLevel.Info, "Session", "linked",
            "runtime=" + Assembly.GetExecutingAssembly().GetName().Name.Replace("autocat.runtime.", "") +
            " pid={0} level={1} source=game-component", GetCurrentProcessId(), level);
    }

    void DiagnosticState(bool normalReady, bool emoteReady, int lifetime) {
        try {
            diagnosticPolls++;
            float now = Time.realtimeSinceStartup;
            int ready = (normalReady ? 1 : 0) | (emoteReady ? 2 : 0);
            if (ready != lastReadiness) {
                diagnostics.Values(LogLevel.Info, "Gifts", "readiness.changed",
                    "normalReady={0} emoteReady={1} source=game-derived-state", normalReady ? 1 : 0,
                    emoteReady ? 1 : 0);
                lastReadiness = ready;
            }
            if (problem != lastDiagnosticProblem) {
                diagnostics.Write(problem == "" ? LogLevel.Info : LogLevel.Warn, "Runtime",
                    problem == "" ? "condition.cleared" : "condition", problem);
                lastDiagnosticProblem = problem;
            }
            bool throttled = running && ((emoting && emoteBudget < emoteRate - 0.01f) || tapScale < 0.99f);
            if (throttled != diagnosticThrottled) {
                diagnostics.Values(throttled ? LogLevel.Warn : LogLevel.Info, "Performance",
                    throttled ? "throttle.active" : "throttle.recovered",
                    "emoteBudget={0} tapScalePermille={1} frameAvgUs={2}", (long)emoteBudget,
                    (long)(tapScale * 1000), (long)(frameAverage * 1000000));
                diagnosticThrottled = throttled;
            }
            if (now >= diagnosticAt) {
                diagnostics.Values(LogLevel.Info, "Emotes", "summary",
                    "callsDelta={0} callsTotal={1} requestedRate={2} cachedTotal={3}",
                    emoteCalls - diagnosticEmotes, emoteCalls, emoteRate, emoteTotal);
                diagnostics.Values(LogLevel.Debug, "Polling", "summary",
                    "iterations={0} lifetime={1} source=process-memory", diagnosticPolls, lifetime);
#if AUTOCAT_MAC
                if (tapsSent != diagnosticTaps)
                    diagnostics.Values(LogLevel.Info, "Clicks", "summary", "sentDelta={0} sentTotal={1} requestedRate={2}",
                        tapsSent - diagnosticTaps, tapsSent, tapRate);
                diagnosticTaps = tapsSent;
#endif
                diagnosticEmotes = emoteCalls;
                diagnosticPolls = 0;
                diagnosticAt = now + 30;
            }
            if (diagnostics.Enabled(LogLevel.Trace) && now >= traceAt) {
                diagnostics.Values(LogLevel.Trace, "Polling", "sample",
                    "lifetime={0} frameAvgUs={1} framePeakUs={2}", lifetime, (long)(frameAverage * 1000000),
                    (long)(framePeak * 1000000));
                traceAt = now + 1;
            }
            PollExchangeDiagnostic(now);
        } catch (Exception e) {
            diagnostics.Fault("Diagnostics", "observation.failed", e);
        }
    }

    sealed class ExchangeObservation {
        public long Id;
        public int Before, Expected, Delta = -1;
        public bool BeforeValid, Completed;
        public float Deadline, Next;
        public object[] Items;
        public long[] Quantities;
    }

    readonly List<ExchangeObservation> exchangeObservations = new List<ExchangeObservation>();
    long exchangeId;

    bool TryExchangeStat(out int value) {
        value = 0;
        try {
            var type =
                Assembly.Load("Heathen.Steamworks").GetType(
                    "Heathen.SteamworksIntegration.API.StatsAndAchievements+Client", true, false);
            var method = type.GetMethod("GetStat", BindingFlags.Public | BindingFlags.Static, null, new[] {
                typeof(string),
                typeof(int).MakeByRefType()
            }, null);
            object[] args = {"Exchanges", 0};
            bool ok = (bool)method.Invoke(null, args);
            value = (int)args[1];
            return ok;
        } catch {
            return false;
        }
    }

    ExchangeObservation ObserveExchangeStart(IList items, int expected) {
        try {
            if (exchangeObservations.Count >= 16) {
                diagnostics.Limited(LogLevel.Warn, "Exchange", "observation.backlog",
                    "Further outcomes cannot be tracked; bounded at 16 requests");
                return null;
            }
            var observation = new ExchangeObservation {
                Id = ++exchangeId,
                Expected = expected,
                Deadline = Time.realtimeSinceStartup + 60,
                Items = new object[items.Count],
                Quantities = new long[items.Count]
            };
            observation.BeforeValid = TryExchangeStat(out observation.Before);
            for (int i = 0; i < items.Count; i++) {
                observation.Items[i] = items[i];
                observation.Quantities[i] = (long)Call(Field(items[i], "RuntimeData"), "GetTotalQuantity");
                if (diagnostics.Enabled(LogLevel.Debug))
                    diagnostics.Values(LogLevel.Debug, "Exchange", "input.observed",
                        "request={0} itemId={1} quantity={2}", observation.Id, (int)Call(items[i], "get_Id"),
                        observation.Quantities[i]);
            }
            exchangeObservations.Add(observation);
            diagnostics.Values(LogLevel.Info, "Exchange", "request.started",
                "request={0} expectedExchanges={1} inputDefinitions={2} cachedSuccessBefore={3}",
                observation.Id, expected, items.Count, observation.BeforeValid ? observation.Before : -1);
            return observation;
        } catch (Exception e) {
            diagnostics.Fault("Exchange", "observation.start.failed", e);
            return null;
        }
    }

    void ObserveExchangeEnd(ExchangeObservation o) {
        if (o == null)return;
        o.Completed = true;
        // The game raises this stat only from a successful exchange callback, before the routine ends. Read here, a
        // later exchange cannot be mistaken for this one.
        int after;
        if (TryExchangeStat(out after) && o.BeforeValid)o.Delta = after - o.Before;
        // Steam may still carry out a request the game gave up on, so let the inventory catch up first.
        if (o.Delta < o.Expected)nextExchange = Time.realtimeSinceStartup + 60;
        diagnostics.Values(LogLevel.Info, "Exchange", "routine.ended",
            "request={0}; awaiting observed result; coroutine end alone is not success", o.Id);
    }

    void PollExchangeDiagnostic(float now) {
        for (int i = exchangeObservations.Count - 1; i >= 0; i--) {
            var o = exchangeObservations[i];
            if (now < o.Next)continue;
            o.Next = now + 1;
            bool expired = now >= o.Deadline;
            if (!o.Completed && !expired)continue;
            long consumed = 0;
            for (int j = 0; j < o.Items.Length; j++) {
                // One entry per slot, so an item can be listed more than once.
                if (Array.IndexOf(o.Items, o.Items[j]) != j)continue;
                long quantity = (long)Call(Field(o.Items[j], "RuntimeData"), "GetTotalQuantity");
                consumed += Math.Max(0, o.Quantities[j] - quantity);
            }
            bool confirmed = o.Completed && o.Delta >= o.Expected && consumed > 0;
            if (!confirmed && !expired)continue;
            if (confirmed)trades += o.Expected;
            diagnostics.Values(confirmed ? LogLevel.Info : LogLevel.Warn, "Exchange",
                confirmed ? "result.confirmed" : "result.unverified",
                "request={0} gameSuccessDelta={1} consumedObserved={2} expected={3}; source=Steam-cache; concurrent manual activity can affect deltas",
                o.Id, o.Delta, consumed, o.Expected);
            exchangeObservations.RemoveAt(i);
        }
    }
}
}
