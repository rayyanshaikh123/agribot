const mongoose = require('mongoose');

const robotDataSchema = new mongoose.Schema(
  {
    demoDatasetId: { type: String, default: null, index: true },
    sensors: {
      // Optional: no soil-moisture sensor is installed for now.
      soilMoisture: {
        type: Number,
        default: null,
      },
      temperature: {
        type: Number,
        required: true,
      },
      humidity: {
        type: Number,
        required: true,
      },
      rainfall: {
        type: Number,
        required: true,
      },
      // Soil pH from the probe (may be an uncalibrated estimate; see robot presence sensorStatus.ph).
      ph: {
        type: Number,
        default: null,
      },
    },
    robot: {
      status: {
        type: String,
        required: true,
        trim: true,
      },
      lastUpdated: {
        type: Date,
        required: true,
      },
    },
    location: {
      latitude: {
        type: Number,
        required: true,
      },
      longitude: {
        type: Number,
        required: true,
      },
    },
  },
  { timestamps: true },
);

module.exports = mongoose.model('RobotData', robotDataSchema);
