'use strict';

function isProcessedCode(code) {
    return /^P\d+$/i.test(String(code || '').trim());
}

/**
 * Standard scoop_config rows per dish (matches data/dishscoops.csv generator).
 * @returns {object[]} rows with scoop_item_name, scoop_item_id, destination_unit, scoop_name, factor, conversion_chain, qty_in_grams, qty_in_ml, qty_in_piece, unused
 */
function buildDishScoopConfigRows(dishName, dishCode) {
    const name = String(dishName || '').trim();
    const code = String(dishCode || '').trim();
    if (!name) return [];

    const processed = isProcessedCode(code);
    const rows = [];

    function push(fields) {
        rows.push({
            scoop_item_name: name,
            scoop_item_id: code || null,
            destination_unit: fields.destination_unit,
            scoop_name: fields.scoop_name,
            factor: fields.factor != null ? Number(fields.factor) : 1,
            conversion_chain: fields.conversion_chain != null ? fields.conversion_chain : null,
            qty_in_grams: fields.qty_in_grams != null ? Number(fields.qty_in_grams) : null,
            qty_in_ml: fields.qty_in_ml != null ? Number(fields.qty_in_ml) : null,
            qty_in_piece: fields.qty_in_piece != null ? Number(fields.qty_in_piece) : null,
            unused: false
        });
    }

    // One dest per dish (default gm). User can switch dest on dishes_scoop.html;
    // old gm/ml/piece cores are deleted. Do not seed all three dest units.
    push({
        destination_unit: 'gm',
        scoop_name: `${name}_gm_reciepe`,
        factor: 1,
        conversion_chain: 'gm:1:gm',
        qty_in_grams: 1,
        qty_in_ml: null,
        qty_in_piece: null
    });

    push({
        destination_unit: 'gm',
        scoop_name: `${name}_1_portion`,
        factor: 250,
        conversion_chain: null,
        qty_in_grams: 250,
        qty_in_ml: null,
        qty_in_piece: null
    });

    if (processed) {
        push({
            destination_unit: 'gm',
            scoop_name: `${name}_gm_in`,
            factor: 1,
            conversion_chain: 'gm:1:gm',
            qty_in_grams: 1,
            qty_in_ml: null,
            qty_in_piece: null
        });
        push({
            destination_unit: 'gm',
            scoop_name: `${name}_gm_out`,
            factor: 1,
            conversion_chain: 'gm:1:gm',
            qty_in_grams: 1,
            qty_in_ml: null,
            qty_in_piece: null
        });
    } else {
        push({
            destination_unit: 'piece',
            scoop_name: `${name}_piece_in`,
            factor: 1,
            conversion_chain: 'portion:1:piece',
            qty_in_grams: null,
            qty_in_ml: null,
            qty_in_piece: 1
        });
        push({
            destination_unit: 'piece',
            scoop_name: `${name}_piece_out`,
            factor: 1,
            conversion_chain: 'portion:1:piece',
            qty_in_grams: null,
            qty_in_ml: null,
            qty_in_piece: 1
        });
    }

    return rows;
}

module.exports = { buildDishScoopConfigRows, isProcessedCode };
