# Paper studies

These are standalone Swift drawings. Neither style is enabled in the app. Both clips use the flight library. The first-throw comparison uses the app's PlaneView and simplified note panels. All backgrounds and note text are synthetic.

Run from the repository root on a Mac with Swift 6.

```sh
mkdir -p /tmp/plane-studies
swiftc -swift-version 6 Sources/Flight/Flight.swift Sources/PaperPlane/PlaneView.swift Studies/*.swift -o /tmp/plane-studies/render
/tmp/plane-studies/render /tmp/plane-studies
```

## Air Letter

Cream stationery with a striped selvage, mountain stamp and arrival postmark.

![Air Letter throw](Air-Letter.gif)
![Light](Air-Letter-1280-light.png)
![Dark](Air-Letter-1280-dark.png)

## Night Atlas

A clipped star chart with gilt edges. The constellation folds onto a swept wing.

![Night Atlas throw](Night-Atlas.gif)
![Light](Night-Atlas-1280-light.png)
![Dark](Night-Atlas-1280-dark.png)
