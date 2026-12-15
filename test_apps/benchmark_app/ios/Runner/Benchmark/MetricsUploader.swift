// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import Foundation

/// Submits gauges to the Datadog metrics intake
/// (https://docs.datadoghq.com/api/latest/metrics/#submit-metrics).
///
/// Nothing is stored on disk or retried: a lost upload is a gap in the graph.
final class MetricsUploader {
    struct Point: Encodable {
        let timestamp: Int64
        let value: Double
    }

    struct Serie: Encodable {
        let metric: String
        /// 3 = gauge.
        let type: Int
        let points: [Point]
        let tags: [String]
        let unit: String?

        static func gauge(
            _ metric: String,
            value: Double,
            timestamp: Int64,
            tags: [String],
            unit: String? = nil
        ) -> Serie {
            Serie(metric: metric, type: 3, points: [Point(timestamp: timestamp, value: value)], tags: tags, unit: unit)
        }
    }

    private struct Payload: Encodable {
        let series: [Serie]
    }

    private let apiKey: String
    private let intake: URL
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    init(apiKey: String, site: String) {
        self.apiKey = apiKey
        self.intake = URL(string: "https://\(Self.apiHost(site: site))/api/v2/series")!
    }

    func submit(_ series: [Serie]) {
        guard !series.isEmpty, !apiKey.isEmpty else { return }
        guard let body = try? JSONEncoder().encode(Payload(series: series)) else { return }

        var request = URLRequest(url: intake)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "DD-API-KEY")
        session.dataTask(with: request) { _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error {
                NSLog("[Benchmark] Metrics upload failed: %@", error.localizedDescription)
            } else if !(200..<300).contains(status) {
                NSLog("[Benchmark] Metrics upload rejected: HTTP %d", status)
            }
        }.resume()
    }

    static func apiHost(site: String) -> String {
        switch site {
        case "us3": return "api.us3.datadoghq.com"
        case "us5": return "api.us5.datadoghq.com"
        case "eu1": return "api.datadoghq.eu"
        case "ap1": return "api.ap1.datadoghq.com"
        case "ap2": return "api.ap2.datadoghq.com"
        case "us1_fed": return "api.ddog-gov.com"
        default: return "api.datadoghq.com"
        }
    }
}
