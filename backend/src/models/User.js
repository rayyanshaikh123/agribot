const mongoose = require('mongoose');

const userSchema = new mongoose.Schema(
  {
    name: {
      type: String,
      required: true,
      trim: true,
    },
    email: {
      type: String,
      required: true,
      unique: true,
      lowercase: true,
      trim: true,
    },
    password: {
      type: String,
      required: true,
    },
    // The farmer's field, used for the weather forecast and the assistant's advice.
    farm: {
      name: { type: String, trim: true },
      latitude: Number,
      longitude: Number,
      areaAcres: Number,
      crop: { type: String, trim: true, default: 'tomato' },
      plantedAt: Date,
      // The field's edge as [latitude, longitude] corners, drawn or walked on the field map.
      boundary: { type: [[Number]], default: undefined },
    },
  },
  {
    timestamps: { createdAt: true, updatedAt: false },
  },
);

module.exports = mongoose.model('User', userSchema);
