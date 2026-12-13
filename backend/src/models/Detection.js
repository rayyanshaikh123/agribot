const mongoose = require('mongoose');

// One crop-disease scan from the robot camera, produced by the Pi's YOLO model.
const detectionSchema = new mongoose.Schema(
  {
    demoDatasetId: { type: String, default: null, index: true },
    summary: {
      status: { type: String, enum: ['healthy', 'disease', 'none'], required: true },
      label: { type: String, required: true },
      confidence: { type: Number, required: true },
    },
    detections: [
      {
        _id: false,
        classId: Number,
        label: String,
        confidence: Number,
        box: [Number],
      },
    ],
    width: Number,
    height: Number,
    inferenceMs: Number,
    // Share of the leaf showing lesions (0-100), estimated by the phone app.
    severity: { type: Number, default: null },
    source: { type: String, default: 'camera' },
    // Where the scan was taken: the robot's position, or the phone's GPS for Lens scans.
    location: {
      latitude: { type: Number, default: null },
      longitude: { type: Number, default: null },
      accuracy: { type: Number, default: null }, // metres
    },
    // Set for scans taken with the phone app; robot scans have no owner and are shared.
    owner: { type: mongoose.Schema.Types.ObjectId, ref: 'User', default: null, index: true },
    // Annotated JPEG as a data URI (downscaled by the Pi to ~800px).
    image: { type: String, default: null },
  },
  { timestamps: true },
);

module.exports = mongoose.model('Detection', detectionSchema);
