// Curated tomato disease management. Every product and dose is transcribed from the
// TNAU Agritech Portal (Tamil Nadu Agricultural University) Integrated Disease Management
// pages linked in `source`; a few widely used cultural practices (watering at the base,
// removing infected plants) are added. The assistant may only quote products and doses from here.
const TNAU = 'https://agritech.tnau.ac.in/crop_protection/';

const TREATMENTS = {
  'Early Blight': {
    pathogen: 'Alternaria solani (fungus)',
    signs: 'Brown spots with concentric "target" rings, usually on older, lower leaves first.',
    spread: 'Survives on crop debris and seed; spread by rain splash and wind. Favoured by warm, humid, rainy weather.',
    cultural: ['Remove and destroy crop debris', 'Rotate with non-tomato crops'],
    biological: [{ product: 'Trichoderma asperellum (seed treatment)', amount: 4, unit: 'g', per: 'kg of seed' }],
    chemical: [
      { product: 'Iprodione 50% WP', amount: 600, unit: 'g', per: 'acre' },
      { product: 'Azoxystrobin 23% SC', amount: 200, unit: 'ml', per: 'acre' },
      { product: 'Mancozeb 35% SC', amount: 1, unit: 'kg', per: 'acre' },
      { product: 'Metiram 70% WG', amount: 1, unit: 'kg', per: 'acre' },
      { product: 'Pyraclostrobin 20% WG', amount: 200, unit: 'g', per: 'acre' },
      { product: 'Zineb 75% WP', amount: 800, unit: 'g', per: 'acre' },
      { product: 'Azoxystrobin 18.2% + Difenoconazole 11.4% SC', amount: 200, unit: 'ml', per: 'acre' },
      { product: 'Metiram 55% + Pyraclostrobin 5% WG', amount: 600, unit: 'g', per: 'acre' },
      { product: 'Tebuconazole 50% + Trifloxystrobin 25% WG', amount: 140, unit: 'g', per: 'acre' },
    ],
    source: `${TNAU}tomato_diseases_2.html`,
  },
  'Late Blight': {
    pathogen: 'Phytophthora infestans (water mould)',
    signs: 'Pale, water-soaked patches that spread fast; white downy growth under leaves in moist weather; brown, firm fruit rot.',
    spread: 'Spreads quickly in cool to mild, very humid or rainy weather. Can destroy a field within days.',
    cultural: ['Ensure proper field drainage', 'Rotate with non-tomato crops', 'Remove and destroy infected plants immediately'],
    biological: [{ product: 'Trichoderma asperellum (soil application)', amount: 1, unit: 'kg', per: 'acre' }],
    chemical: [
      { product: 'Cyazofamid 34.5% SC', amount: 80, unit: 'ml', per: 'acre' },
      { product: 'Azoxystrobin 23% SC', amount: 200, unit: 'ml', per: 'acre' },
      { product: 'Mancozeb 35% SC', amount: 1000, unit: 'g', per: 'acre' },
      { product: 'Zineb 75% WP', amount: 800, unit: 'g', per: 'acre' },
      { product: 'Azoxystrobin 18.2% + Difenoconazole 11.4% SC', amount: 200, unit: 'ml', per: 'acre' },
    ],
    source: `${TNAU}tomato_diseases_8.html`,
  },
  'Bacterial Spot': {
    pathogen: 'Xanthomonas axonopodis pv. vesicatoria (bacterium)',
    signs: 'Small brown, water-soaked, round spots with a yellow halo on leaves; small raised spots on green fruit.',
    spread: 'Carried on seed and crop debris; spread by rain splash. Favoured by wet weather and heavy dew.',
    cultural: ['Use disease-free seed', 'Avoid overhead irrigation; water at the base', 'Remove and destroy spotted leaves'],
    biological: [],
    chemical: [{ product: 'Streptocycline (40-100 ppm spray)', amount: 20, unit: 'g', per: 'acre' }],
    source: `${TNAU}tomato_diseases_11.html`,
  },
  'Yellow Leaf Curl Virus': {
    pathogen: 'Tomato leaf curl virus, spread by whiteflies (Bemisia tabaci)',
    signs: 'Leaves curl upward, turn yellow and stay small; plants are stunted and set little fruit.',
    spread: 'Whiteflies carry the virus from plant to plant. Infected plants cannot be cured, so control the whiteflies.',
    cultural: [
      'Raise the nursery under protection (insect-proof net)',
      'Grow sorghum, maize or bajra as a barrier crop',
      'Use disease-free seed',
      'Install yellow sticky traps (5 per acre)',
      'Remove the weed host Abutilon indicum',
      'Uproot and destroy infected plants',
    ],
    biological: [],
    chemical: [
      { product: 'Dimethoate 30 EC', amount: 200, unit: 'ml', per: 'acre' },
      { product: 'Methyl demeton 25 EC', amount: 200, unit: 'ml', per: 'acre' },
      { product: 'Thiamethoxam 25 WG', amount: 200, unit: 'g', per: 'acre' },
      { product: 'Imidacloprid 17.8 SL', amount: 200, unit: 'ml', per: 'acre' },
    ],
    source: `${TNAU}tomato_diseases_6.html`,
  },
  Healthy: {
    pathogen: null,
    signs: 'No disease detected.',
    spread: null,
    cultural: ['Keep scanning every few days', 'Water at the base and keep leaves dry', 'Remove old, yellowing lower leaves'],
    biological: [],
    chemical: [],
    source: null,
  },
};

const SAFETY = [
  'Use one product from the list, not a mix, and follow its label for water volume and re-spray interval.',
  'Rotate between products with different active ingredients to avoid resistance.',
  'Wear gloves and a mask while spraying, and respect the pre-harvest interval on the label.',
];

function round(value) {
  return value >= 100 ? Math.round(value) : Math.round(value * 10) / 10;
}

// Treatment plan for one disease, with per-acre doses scaled to the farm's area when known.
function treatmentPlan(disease, areaAcres) {
  const key = Object.keys(TREATMENTS).find((name) => name.toLowerCase() === String(disease).trim().toLowerCase());
  if (!key) return null;
  const t = TREATMENTS[key];
  const scale = (item) => ({
    product: item.product,
    dose: `${item.amount} ${item.unit} per ${item.per}`,
    ...(item.per === 'acre' && areaAcres ? { totalForField: `${round(item.amount * areaAcres)} ${item.unit} for ${areaAcres} acres` } : {}),
  });
  return {
    disease: key,
    pathogen: t.pathogen,
    signs: t.signs,
    spread: t.spread,
    cultural: t.cultural,
    biological: t.biological.map(scale),
    chemical: t.chemical.map(scale),
    safety: t.chemical.length ? SAFETY : [],
    source: t.source ? `TNAU Agritech Portal: ${t.source}` : null,
  };
}

module.exports = { TREATMENTS, treatmentPlan };
