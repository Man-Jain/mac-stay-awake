import Foundation
import StayAwakeSMC

func printUsage() {
    let text = """
    stay-awake-fan — AppleSMC fan controller for StayAwake

    Usage:
      stay-awake-fan status
      stay-awake-fan auto
      stay-awake-fan max
      stay-awake-fan percent <0-100>
    """
    print(text)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    printUsage()
    exit(1)
}

do {
    let client = try SMCClient()

    switch cmd {
    case "status":
        let telemetry = client.readFanTelemetry()
        if telemetry.fans.isEmpty {
            print("fans=0")
        } else {
            for fan in telemetry.fans {
                let mode = fan.isManual ? "manual" : "auto"
                print("fan\(fan.index) actual=\(fan.actualRPM) target=\(fan.targetRPM) min=\(fan.minRPM) max=\(fan.maxRPM) mode=\(mode)")
            }
        }
        if let temp = telemetry.cpuTempCelsius {
            print("temp=\(temp)C")
        }

    case "auto":
        try client.setFansAuto()
        print("Fans set to automatic control.")

    case "max":
        try client.setFansMax()
        print("Fans set to maximum speed.")

    case "percent":
        guard args.count >= 2, let pct = Int(args[1]), (0...100).contains(pct) else {
            fputs("Error: percent requires an integer between 0 and 100.\n", stderr)
            exit(2)
        }
        try client.setFansPercent(pct)
        print("Fans set to \(pct)%.")

    case "-h", "--help", "help":
        printUsage()

    default:
        fputs("Unknown command: \(cmd)\n", stderr)
        printUsage()
        exit(2)
    }
} catch {
    fputs("stay-awake-fan error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
