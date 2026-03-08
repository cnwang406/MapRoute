import CoreLocation
import Foundation
import MapKit

enum CLIError: Error, CustomStringConvertible {
    case missingValue(String)
    case invalidCoordinate(String)
    case missingArgument(String)
    case unknownArgument(String)
    case duplicateArgument(String)
    case geocodingFailed(String)
    case routeNotFound

    var description: String {
        switch self {
        case .missingValue(let flag):
            return "Missing value for \(flag)."
        case .invalidCoordinate(let value):
            return "Invalid coordinate '\(value)'. Expected format: lat,lon"
        case .missingArgument(let arg):
            return "Missing required argument: \(arg)"
        case .unknownArgument(let arg):
            return "Unknown argument: \(arg)"
        case .duplicateArgument(let arg):
            return "Duplicate argument for endpoint: \(arg)"
        case .geocodingFailed(let address):
            return "Unable to resolve address: \(address)"
        case .routeNotFound:
            return "No route found."
        }
    }
}

enum EndpointInput {
    case coordinate(CLLocationCoordinate2D)
    case address(String)
}

struct RouteInput {
    let from: EndpointInput
    let to: EndpointInput
}

func parseCoordinate(_ raw: String) throws -> CLLocationCoordinate2D {
    let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
    guard parts.count == 2,
        let lat = Double(parts[0].trimmingCharacters(in: .whitespaces)),
        let lon = Double(parts[1].trimmingCharacters(in: .whitespaces)),
        (-90.0...90.0).contains(lat),
        (-180.0...180.0).contains(lon)
    else {
        throw CLIError.invalidCoordinate(raw)
    }

    return CLLocationCoordinate2D(latitude: lat, longitude: lon)
}

func parseEndpointValue(_ raw: String) throws -> EndpointInput {
    if let coordinate = try? parseCoordinate(raw) {
        return .coordinate(coordinate)
    }

    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
        throw CLIError.invalidCoordinate(raw)
    }
    return .address(trimmed)
}

func parseArguments(_ args: [String]) throws -> RouteInput {
    var fromValue: EndpointInput?
    var toValue: EndpointInput?

    func setFrom(_ value: EndpointInput, flag: String) throws {
        guard fromValue == nil else {
            throw CLIError.duplicateArgument("--from / --fromAddr (received \(flag))")
        }
        fromValue = value
    }

    func setTo(_ value: EndpointInput, flag: String) throws {
        guard toValue == nil else {
            throw CLIError.duplicateArgument("--to / --toAddr (received \(flag))")
        }
        toValue = value
    }

    var i = 0
    while i < args.count {
        switch args[i] {
        case "--from":
            let next = i + 1
            guard next < args.count else { throw CLIError.missingValue("--from") }
            try setFrom(try parseEndpointValue(args[next]), flag: "--from")
            i += 2
        case "--fromAddr":
            let next = i + 1
            guard next < args.count else { throw CLIError.missingValue("--fromAddr") }
            let value = args[next].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw CLIError.missingValue("--fromAddr") }
            try setFrom(.address(value), flag: "--fromAddr")
            i += 2
        case "--to":
            let next = i + 1
            guard next < args.count else { throw CLIError.missingValue("--to") }
            try setTo(try parseEndpointValue(args[next]), flag: "--to")
            i += 2
        case "--toAddr":
            let next = i + 1
            guard next < args.count else { throw CLIError.missingValue("--toAddr") }
            let value = args[next].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw CLIError.missingValue("--toAddr") }
            try setTo(.address(value), flag: "--toAddr")
            i += 2
        case "--help", "-h":
            printUsageAndExit(code: 0)
        default:
            throw CLIError.unknownArgument(args[i])
        }
    }

    guard let fromValue else { throw CLIError.missingArgument("--from") }
    guard let toValue else { throw CLIError.missingArgument("--to") }

    return RouteInput(from: fromValue, to: toValue)
}

func printUsageAndExit(code: Int32 = 1) -> Never {
    let usage = """
        Usage:
          maproute --from <lat,lon|address> --to <lat,lon|address>
          maproute --fromAddr <address> --toAddr <address>

        Example:
          maproute --from 24.7, 120.9 --to 23.8, 121.5
          maproute --from 24.7, 120.9 --to 花蓮理想大地
          maproute --fromAddr 花蓮理想大地 --toAddr 台北101購物中心
        """
    print(usage)
    Foundation.exit(code)
}

func geocodeAddress(_ address: String) async throws -> CLLocationCoordinate2D {
    let placemarks: [CLPlacemark]
    do {
        placemarks = try await CLGeocoder().geocodeAddressString(address)
    } catch {
        throw CLIError.geocodingFailed(address)
    }

    guard let coordinate = placemarks.first?.location?.coordinate else {
        throw CLIError.geocodingFailed(address)
    }
    return coordinate
}

func resolveEndpoint(_ endpoint: EndpointInput) async throws -> CLLocationCoordinate2D {
    switch endpoint {
    case .coordinate(let value):
        return value
    case .address(let value):
        return try await geocodeAddress(value)
    }
}

func fetchRoute(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> MKRoute {
    let request = MKDirections.Request()
    request.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
    request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to))
    request.transportType = .automobile

    let directions = MKDirections(request: request)
    let response = try await directions.calculate()

    guard let route = response.routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime })
    else {
        throw CLIError.routeNotFound
    }

    return route
}

@main
struct MapRouteCLI {
    static func main() async {
        do {
            let input = try parseArguments(Array(CommandLine.arguments.dropFirst()))
            async let from = resolveEndpoint(input.from)
            async let to = resolveEndpoint(input.to)
            let route = try await fetchRoute(from: from, to: to)

            let formatter = MeasurementFormatter()
            formatter.unitStyle = .medium
            formatter.unitOptions = .providedUnit
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.numberFormatter.maximumFractionDigits = 1
            let distance = formatter.string(
                from: Measurement(value: route.distance / 1000.0, unit: UnitLength.kilometers))

            let duration = Duration.seconds(route.expectedTravelTime)
            let durationText = duration.formatted(
                .units(allowed: [.hours, .minutes], width: .wide)
                    .locale(Locale(identifier: "en_US_POSIX"))
            )

            print("distance: \(distance)")
            print("travel_time: \(durationText)")
        } catch {
            fputs("Error: \(error)\n\n", stderr)
            printUsageAndExit()
        }
    }
}
