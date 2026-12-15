// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import Darwin
import Foundation

/// Samples the app's CPU and memory and uploads them as Datadog metrics.
///
/// Memory follows the iOS benchmark runner (`phys_footprint`, the value Xcode
/// shows as "Memory Use"), reporting the highest value of each interval.
///
/// CPU is the share of one core the app used over each interval (100 = one
/// core fully busy), computed from the CPU time of the task and its threads.
/// It is split by Flutter thread:
///
/// - `main`: the platform thread. Since Flutter 3.29 it also runs the Dart UI
///   isolate (build, layout, Session Replay capture).
/// - `ui`: the Dart UI thread, when not merged with the platform thread.
/// - `raster`: Flutter's raster thread.
/// - `dart`: Dart VM worker threads: background isolates (the Session Replay
///   processor), garbage collection, compilation.
/// - `other`: everything else, including threads that ended in the interval.
final class BenchmarkVitals {
    private let uploader: MetricsUploader
    private let tags: [String]
    private let interval: TimeInterval
    private let queue = DispatchQueue(label: "com.datadoghq.benchmarks.vitals", qos: .utility)

    private var memoryTimer: DispatchSourceTimer?
    private var flushTimer: DispatchSourceTimer?

    private let mainThread: thread_t
    private var maxFootprint: Double = 0
    private var lastSample: CPUSample?
    private var pending: [MetricsUploader.Serie] = []

    init(uploader: MetricsUploader, tags: [String], interval: TimeInterval) {
        precondition(Thread.isMainThread, "BenchmarkVitals must be created on the main thread")
        self.uploader = uploader
        self.tags = tags
        self.interval = interval
        self.mainThread = pthread_mach_thread_np(pthread_self())
    }

    func start() {
        queue.async { [self] in
            lastSample = sampleCPU()

            let memoryTimer = DispatchSource.makeTimerSource(queue: queue)
            memoryTimer.schedule(deadline: .now(), repeating: .milliseconds(250), leeway: .milliseconds(25))
            memoryTimer.setEventHandler { [weak self] in self?.sampleMemory() }
            memoryTimer.activate()
            self.memoryTimer = memoryTimer

            let flushTimer = DispatchSource.makeTimerSource(queue: queue)
            flushTimer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(100))
            flushTimer.setEventHandler { [weak self] in self?.flush() }
            flushTimer.activate()
            self.flushTimer = flushTimer
        }
    }

    func record(gauges: [String: Double], timestamp: Int64) {
        queue.async { [self] in
            for (name, value) in gauges where value.isFinite {
                pending.append(.gauge(name, value: value, timestamp: timestamp, tags: tags))
            }
        }
    }

    // MARK: - Sampling

    private func sampleMemory() {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            maxFootprint = max(maxFootprint, Double(info.phys_footprint))
        }
    }

    private enum Category: String, CaseIterable {
        case main
        case uiThread = "ui"
        case raster
        case dart
    }

    private struct CPUSample {
        let uptime: TimeInterval
        /// CPU time (seconds) of the whole task, including ended threads.
        let total: Double
        /// CPU time (seconds) of each live thread, by thread ID.
        let threads: [UInt64: (category: Category?, time: Double)]
    }

    private func category(of thread: thread_t, name: String) -> Category? {
        if thread == mainThread { return .main }
        if name.hasSuffix(".ui") { return .uiThread }
        if name.hasSuffix(".raster") { return .raster }
        if name.hasPrefix("DartWorker") { return .dart }
        return nil
    }

    private func sampleCPU() -> CPUSample? {
        var list: thread_act_array_t?
        var count = mach_msg_type_number_t()
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return nil }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: list)),
                vm_size_t(Int(count) * MemoryLayout<thread_t>.stride)
            )
        }

        var threads: [UInt64: (Category?, Double)] = [:]
        var liveTotal = 0.0
        for index in 0..<Int(count) {
            let thread = list[index]

            var basic = thread_basic_info()
            var basicCount = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let basicResult = withUnsafeMutablePointer(to: &basic) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) {
                    thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &basicCount)
                }
            }
            guard basicResult == KERN_SUCCESS else { continue }
            let time = seconds(basic.user_time) + seconds(basic.system_time)
            liveTotal += time

            var identifier = thread_identifier_info()
            var identifierCount = mach_msg_type_number_t(
                MemoryLayout<thread_identifier_info>.size / MemoryLayout<integer_t>.size
            )
            let identifierResult = withUnsafeMutablePointer(to: &identifier) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(identifierCount)) {
                    thread_info(thread, thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &identifierCount)
                }
            }
            guard identifierResult == KERN_SUCCESS else { continue }

            threads[identifier.thread_id] = (category(of: thread, name: threadName(thread)), time)
        }

        // CPU time of threads that already ended.
        var task = mach_task_basic_info()
        var taskCount = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let taskResult = withUnsafeMutablePointer(to: &task) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(taskCount)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &taskCount)
            }
        }
        let ended = taskResult == KERN_SUCCESS ? seconds(task.user_time) + seconds(task.system_time) : 0

        return CPUSample(
            uptime: ProcessInfo.processInfo.systemUptime,
            total: ended + liveTotal,
            threads: threads.mapValues { (category: $0.0, time: $0.1) }
        )
    }

    private func threadName(_ thread: thread_t) -> String {
        var info = thread_extended_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(thread, thread_flavor_t(THREAD_EXTENDED_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return "" }
        return withUnsafeBytes(of: &info.pth_name) { buffer in
            String(bytes: buffer.prefix(while: { $0 != 0 }), encoding: .utf8) ?? ""
        }
    }

    private func seconds(_ time: time_value_t) -> Double {
        Double(time.seconds) + Double(time.microseconds) / 1_000_000
    }

    // MARK: - Upload

    private func flush() {
        let timestamp = Int64(Date().timeIntervalSince1970)
        var series = pending
        pending.removeAll()

        if let current = sampleCPU() {
            if let previous = lastSample {
                series += cpuSeries(from: previous, to: current, timestamp: timestamp)
            }
            lastSample = current
        }

        if maxFootprint > 0 {
            series.append(.gauge(
                "flutter.benchmark.memory",
                value: maxFootprint,
                timestamp: timestamp,
                tags: tags,
                unit: "byte"
            ))
            maxFootprint = 0
        }

        uploader.submit(series)
    }

    /// CPU usage between two samples, in % of one core.
    private func cpuSeries(
        from previous: CPUSample,
        to current: CPUSample,
        timestamp: Int64
    ) -> [MetricsUploader.Serie] {
        let wall = current.uptime - previous.uptime
        guard wall > 0 else { return [] }

        let total = max(0, current.total - previous.total)
        var byCategory: [Category: Double] = [:]
        for (id, thread) in current.threads {
            guard let category = thread.category else { continue }
            // A thread that started in this interval counts from zero.
            let delta = thread.time - (previous.threads[id]?.time ?? 0)
            byCategory[category, default: 0] += max(0, delta)
        }
        let other = max(0, total - byCategory.values.reduce(0, +))
        let percent = { (time: Double) in time / wall * 100 }

        NSLog(
            "[Benchmark] cpu=%.1f%% main=%.1f%% raster=%.1f%% dart=%.1f%% memory=%.1fMB",
            percent(total),
            percent(byCategory[.main] ?? 0),
            percent(byCategory[.raster] ?? 0),
            percent(byCategory[.dart] ?? 0),
            maxFootprint / 1_048_576
        )

        let values: [(String, Double)] = [("flutter.benchmark.cpu", total)]
            + Category.allCases.map { ("flutter.benchmark.cpu.\($0.rawValue)", byCategory[$0] ?? 0) }
            + [("flutter.benchmark.cpu.other", other)]
        return values.map { name, time in
            .gauge(name, value: percent(time), timestamp: timestamp, tags: tags, unit: "percent")
        }
    }
}
