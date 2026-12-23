import SwiftUI
import UIKit
import UserNotifications

// Reminders from a tour's bookings (Plan OK P2): the wearer's times, and the tour a tapped reminder
// opens. The times are the same for every tour.

struct TripReminderSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tripRemindersEnabled") private var enabled = true
    @AppStorage("tripCheckInHours") private var checkInHours = 24
    @AppStorage("tripInternationalMinutes") private var internationalMinutes = 120
    @AppStorage("tripDomesticMinutes") private var domesticMinutes = 60
    @AppStorage("tripStayMinute") private var stayMinute = 8 * 60
    @State private var notificationsOff = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Trip reminders", isOn: $enabled)
                        .accessibilityIdentifier("tripReminders.enabled")
                } footer: {
                    Text("A notification on this phone, also spoken when you're wearing your glasses or a headset. They come from the bookings on all your tours, and use the times as booked.")
                }
                if enabled {
                    if notificationsOff { notificationsSection }
                    Section {
                        Picker("Flight check-in", selection: $checkInHours) {
                            ForEach(Self.choices(BookingReminderSettings.checkInChoices, with: checkInHours), id: \.offset) { _, hours in
                                Text(verbatim: Self.length(hours * 60)).tag(hours)
                            }
                        }
                        .accessibilityIdentifier("tripReminders.checkIn")
                        airportPicker("At the airport, international", selection: $internationalMinutes)
                        airportPicker("At the airport, domestic", selection: $domesticMinutes)
                            .accessibilityIdentifier("tripReminders.domestic")
                    } header: {
                        Text("Before a flight leaves")
                    } footer: {
                        Text("The airport reminder comes 2 hours before you want to be there. A flight reminder due between \(Self.clock(22)) and \(Self.clock(7)) comes the evening before or that morning. With My Day on, Apple Maps works out when to leave for the airport.")
                    }
                    Section {
                        DatePicker("Check-in and check-out days", selection: stayTime, displayedComponents: .hourAndMinute)
                            .accessibilityIdentifier("tripReminders.stays")
                    } header: {
                        Text("Stays")
                    }
                }
            }
            .ogFormStyle()
            .navigationTitle("Trip reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("tripReminders.done")
                }
            }
            .task { await readNotificationSetting() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await readNotificationSetting() }
            }
        }
    }

    private var notificationsSection: some View {
        Section {
            OGStatusLabel("Notifications are off for Avenkin, so these reminders can't be shown.", kind: .warn)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
    }

    private func airportPicker(_ title: LocalizedStringKey, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(Self.choices(BookingReminderSettings.airportChoices, with: selection.wrappedValue), id: \.offset) { _, minutes in
                Text(verbatim: Self.length(minutes)).tag(minutes)
            }
        }
    }

    /// The choices, with the saved one among them whatever it is.
    private static func choices(_ choices: [Int], with saved: Int) -> [(offset: Int, element: Int)] {
        Array(Set(choices + [saved]).sorted().enumerated())
    }

    /// "1 hr, 30 min", in the phone's language. Short, so a picker shows it whole at the largest text
    /// size; the section's header says what it is before.
    private static func length(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private static func clock(_ hour: Int) -> String {
        (Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()).formatted(date: .omitted, time: .shortened)
    }

    private var stayTime: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: stayMinute / 60, minute: stayMinute % 60, second: 0, of: Date()) ?? Date() },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                stayMinute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }

    private func readNotificationSetting() async {
        notificationsOff = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}

/// The tour a tapped trip reminder opens.
struct TripReminderHost: View {
    @ObservedObject var reminders: BookingReminderScheduler
    @ObservedObject var appState: AppState

    var body: some View {
        Color.clear
            .sheet(item: $reminders.openedTour) { persona in
                NavigationStack {
                    ProjectDetailView(project: persona)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Done") { reminders.openedTour = nil } }
                        }
                }
                .environmentObject(appState)
            }
    }
}

/// The reminder settings and the calendar's answer, kept off the project screen's own long list of
/// sheets.
struct TourBookingExtras: ViewModifier {
    @Binding var showsReminders: Bool
    @Binding var calendarMessage: String?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showsReminders) { TripReminderSettingsSheet() }
            .alert("Calendar", isPresented: Binding(get: { calendarMessage != nil }, set: { if !$0 { calendarMessage = nil } })) {
                Button("OK") { calendarMessage = nil }
            } message: { Text(verbatim: calendarMessage ?? "") }
    }
}
