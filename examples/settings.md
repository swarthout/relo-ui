# Account settings

An editable account section with a local draft, a reusable row slot, busy feedback and host-owned Privacy navigation. Extracted from the technical design; the host supplies its existing SettingsService and navigator.

## Data

```json
{"name": "Scott", "notifications": true}
```

## Template

```xml
<UI>
  <Component name="SettingsRow" props="title">
    <Row class="gap-3 items-center">
      <Text bind-text="props.title" class="font-body text-primary flex-1" />
      <Slot />
    </Row>
  </Component>

  <Component name="SettingsPanel" props="initialName, initialNotifications">
    <Column state="{name: props.initialName,
                    notifications: props.initialNotifications,
                    saving: false, error: null}"
            class="gap-3 p-4 bg-surface">
      <Text text="Account settings" class="font-title text-primary" />
      <TextField label="Display name" model="name"
                 bind-enabled="not saving" contentType="name" />
      <SettingsRow title="Notifications">
        <Toggle label="Notifications" model="notifications"
                bind-enabled="not saving" />
      </SettingsRow>
      <Text if="error != null" bind-text="error"
            class="font-body text-danger" />
      <Progress show="saving" label="Saving settings" />
      <Button title="Save" class="button-prominent"
              bind-enabled="not saving and name != ''"
              on-press.busy="saving"
              on-press="
                let draft be {name: name, notifications: notifications};
                set error to null;
                try
                  call settings.save with draft into saved;
                  set name to saved.name;
                  set notifications to saved.notifications;
                  emit saved with saved
                catch failure
                  set error to failure.message
                end
              " />
      <Button title="Privacy" class="button-plain"
              on-press="navigate 'privacy'" />
    </Column>
  </Component>

  <SettingsPanel bind-initialName="data.name"
                 bind-initialNotifications="data.notifications" />
</UI>
```

## Host integration

The save action validates input and returns canonical values. This is the service registration from the design:

```swift
import Foundation
import ReloUI

struct SaveSettingsInput: Codable, Sendable {
    let name: String
    let notifications: Bool
}

struct SavedSettings: Codable, Sendable {
    let name: String
    let notifications: Bool
}

protocol SettingsService: Sendable {
    func save(name: String, notifications: Bool) async throws -> SavedSettings
}

@MainActor
func registerSettings(
    in runtime: ReloUI,
    service: any SettingsService
) {
    runtime.action("settings.save") { (input: SaveSettingsInput) async throws -> SavedSettings in
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 400 else {
            throw ActionError(code: "invalidArguments",
                              message: "Enter a name of at most 400 UTF-8 bytes.")
        }
        try Task.checkCancellation()
        do {
            let saved = try await service.save(
                name: name,
                notifications: input.notifications
            )
            try Task.checkCancellation()
            return saved
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Production adapter maps auth/validation/network failures precisely.
            throw ActionError(code: "unavailable",
                              message: "Settings could not be saved. Try again.")
        }
    }
}
```

Before creating the session, call `registerSettings(in: runtime, service: service)` and assign `runtime.navigation`. Register the `privacy` route; handle the root `saved` event to update existing account UI. The same template works in UIKit/SwiftUI and Android View/Compose hosts; Kotlin registers the equivalent suspending action.

New initial props do not overwrite the draft. Save disables editing until completion, errors retain the draft, and returning from Privacy keeps the same session. For the optional Go server and authenticated transport examples, see Sections 14–15 of the [design](../native-ui-technical-design.md#14-go-server-example).
