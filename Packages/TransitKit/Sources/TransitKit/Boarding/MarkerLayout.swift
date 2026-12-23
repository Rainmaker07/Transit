/// Places small markers along a line so that none covers another.
public enum MarkerLayout {
    /// Where to draw markers wanted at `wanted`, at least `gap` apart and inside `range`, in the order given.
    /// Markers that would collide move apart around the spot they share. With more markers than fit,
    /// they are spaced evenly.
    public static func spread(_ wanted: [Double], gap: Double, within range: ClosedRange<Double>) -> [Double] {
        guard !wanted.isEmpty else { return [] }
        let order = wanted.indices.sorted { (wanted[$0], $0) < (wanted[$1], $1) }
        let step = wanted.count > 1 ? min(gap, (range.upperBound - range.lowerBound) / Double(wanted.count - 1)) : gap

        // Runs of markers that touch, each kept centred on the mean of where its markers want to be.
        var runs: [(sum: Double, count: Int)] = []
        func start(_ run: (sum: Double, count: Int)) -> Double {
            let width = Double(run.count - 1) * step
            let centred = run.sum / Double(run.count) - width / 2
            return min(max(centred, range.lowerBound), max(range.lowerBound, range.upperBound - width))
        }
        for index in order {
            var run = (sum: wanted[index], count: 1)
            while let last = runs.last, start(last) + Double(last.count) * step > start(run) {
                run = (last.sum + run.sum, last.count + run.count)
                runs.removeLast()
            }
            runs.append(run)
        }

        var result = wanted
        var next = 0
        for run in runs {
            for offset in 0..<run.count {
                result[order[next]] = start(run) + Double(offset) * step
                next += 1
            }
        }
        return result
    }
}
