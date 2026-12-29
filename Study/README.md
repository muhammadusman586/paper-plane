# Paper Plane

![Writing a note, folding, throwing, landing and opening it](Paper-Plane.gif)

| Writing                               | Landed                               | Opened                              |
| ------------------------------------- | ------------------------------------ | ----------------------------------- |
| ![Light writing](write-light-390.png) | ![Light plane](landed-light-390.png) | ![Light note](opened-light-390.png) |
| ![Dark writing](write-dark-390.png)   | ![Dark plane](landed-dark-390.png)   | ![Dark note](opened-dark-390.png)   |

This standalone Swift study folds one sheet along three sets of hinges and projects the faces and their shadow onto a plain background. It uses the app's flight library. The note, name and time are examples. The controls are drawn for review. The app stays unchanged.

To render the clip and both still sizes from the repository root on macOS with Swift 6, run the following.

```sh
mkdir -p .build/study
swiftc -swift-version 6 Sources/Flight/Flight.swift Study/*.swift -o .build/study/render
.build/study/render .build/study
```
