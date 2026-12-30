import 'package:flutter/material.dart';

/// How every popup menu opens. Material's default takes 300 ms to finish; with this the
/// menu is fully drawn within 100 ms of the tap, counting the frames around the animation.
const kMenuAnimationStyle = AnimationStyle(
  duration: Duration(milliseconds: 50),
);
