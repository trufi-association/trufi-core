# Trufi Core About Module
In this module we keep all information about the About Page.

## Support section (opt-in)

Pass `AboutScreenConfig.support` to turn the screen into a support page: the
title becomes "Support" and a card with a "Send feedback" button, the contact
email and the social links is added above the Licenses button. The default
Contact section is dropped so the email is not shown twice. Without it the
screen is unchanged.

```dart
AboutScreenConfig(
  // ...
  support: AboutSupportConfig(
    feedback: FeedbackConfig(feedbackUrl: 'https://example.org/feedback'),
    socialMediaLinks: socialMediaLinks,
  ),
)
```
