//
//  NotificationStatus.swift
//  CacaoMenuBar
//
//  The bell in the menu bar: the notifications not dealt with, and Do Not
//  Disturb.
//

import CacaoSDL
import CacaoShellKit
import Foundation

/// A bell, filled when there are notifications, with a line through it when
/// they don't disturb. Clicking it shows them.
struct NotificationStatus: View {

    @ObservedObject var notifications = Notifications.shared

    @State private var isShowingList = false

    private static let width: CGFloat = 320

    var body: some View {
        Button {
            isShowingList.toggle()
        } label: {
            Image(systemName: symbolName)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isShowingList) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Notifications")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if !notifications.list.isEmpty {
                        Button("Clear All") {
                            notifications.closeAll()
                        }
                        .font(.system(size: 12))
                    }
                }
                if notifications.list.isEmpty {
                    Text("No Notifications")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(notifications.list) { notification in
                                NotificationRow(notification: notification)
                                Divider()
                            }
                        }
                    }
                    .frame(height: min(CGFloat(notifications.list.count) * NotificationRow.height, 340))
                }
                Toggle("Do Not Disturb", isOn: Binding(
                    get: { notifications.rules.doNotDisturb },
                    set: { notifications.setDoNotDisturb($0) }
                ))
            }
            .frame(width: Self.width)
        }
    }

    private var symbolName: String {
        if notifications.rules.doNotDisturb { return "bell.slash" }
        return notifications.list.isEmpty ? "bell" : "bell.fill"
    }
}

/// A notification in the list. Clicking it does what clicking its banner
/// did.
private struct NotificationRow: View {

    static let height: CGFloat = 68

    let notification: DesktopNotification

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(notification.appName.isEmpty ? "Notification" : notification.appName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(notification.summary)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if !notification.body.isEmpty {
                    Text(notification.body)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Not a button, which would close the list too, as a menu's
            // item does.
            Image(systemName: "xmark")
                .font(.system(size: 11))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
                .onTapGesture {
                    Notifications.shared.close(notification)
                }
                .accessibilityLabel("Close")
        }
        .padding(.vertical, 8)
        .frame(height: Self.height - 1, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            Notifications.shared.choose(notification)
        }
    }
}
