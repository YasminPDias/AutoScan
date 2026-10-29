import Flutter
import ObjectiveC.runtime
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    StripeCardFormPostalCodeRemover.install()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    StripeCardFormPostalCodeRemover.install()
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

/// O `STPCardFormView` (usado pelo `CardFormField` do `flutter_stripe` no iOS)
/// ignora o parâmetro `enablePostalCode: false` por limitação do SDK nativo da Stripe.
/// Este helper oculta a linha do `STPPostalCodeInputTextField` assim que o componente
/// é montado, fazendo com que o `STPCardFormView` não exiba nem exija o Postal Code.
private enum StripeCardFormPostalCodeRemover {
  private static var installed = false

  static func install() {
    guard !installed else { return }
    installed = true

    guard let postalCodeClass: AnyClass =
      NSClassFromString("StripePaymentsUI.STPPostalCodeInputTextField")
      ?? NSClassFromString("_TtC16StripePaymentsUI27STPPostalCodeInputTextField")
    else {
      return
    }

    swizzle(
      cls: postalCodeClass,
      original: #selector(UIView.didMoveToWindow),
      swizzled: #selector(UIView.autoscan_postalCode_didMoveToWindow)
    )
    swizzle(
      cls: postalCodeClass,
      original: #selector(UIView.layoutSubviews),
      swizzled: #selector(UIView.autoscan_postalCode_layoutSubviews)
    )
  }

  private static func swizzle(cls: AnyClass, original: Selector, swizzled: Selector) {
    guard let originalMethod = class_getInstanceMethod(cls, original),
          let swizzledMethod = class_getInstanceMethod(UIView.self, swizzled)
    else {
      return
    }

    let didAdd = class_addMethod(
      cls,
      original,
      method_getImplementation(swizzledMethod),
      method_getTypeEncoding(swizzledMethod)
    )

    if didAdd {
      class_replaceMethod(
        cls,
        swizzled,
        method_getImplementation(originalMethod),
        method_getTypeEncoding(originalMethod)
      )
    } else {
      method_exchangeImplementations(originalMethod, swizzledMethod)
    }
  }
}

extension UIView {
  @objc fileprivate func autoscan_postalCode_didMoveToWindow() {
    self.autoscan_postalCode_didMoveToWindow()
    self.autoscan_hidePostalCodeRowIfNeeded()
  }

  @objc fileprivate func autoscan_postalCode_layoutSubviews() {
    self.autoscan_postalCode_layoutSubviews()
    self.autoscan_hidePostalCodeRowIfNeeded()
  }

  fileprivate func autoscan_hidePostalCodeRowIfNeeded() {
    guard String(describing: type(of: self)) == "STPPostalCodeInputTextField" else {
      return
    }
    if !self.isHidden {
      self.isHidden = true
    }
    if self.isFirstResponder {
      _ = self.resignFirstResponder()
    }
    if let rowView = self.superview as? UIStackView {
      if !rowView.isHidden {
        rowView.isHidden = true
        rowView.invalidateIntrinsicContentSize()
        rowView.superview?.invalidateIntrinsicContentSize()
        rowView.superview?.setNeedsLayout()
      }
      self.removeFromSuperview()
    }
  }
}
